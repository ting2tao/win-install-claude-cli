"""Resolve stable releases on the build host and assemble self-contained Windows ZIPs."""
import argparse
import base64
import hashlib
import json
import os
import re
import shutil
import subprocess
import tarfile
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import urlparse
from xml.etree import ElementTree

import yaml

ROOT = Path(__file__).resolve().parent
ARCHES = ("x64", "arm64")
CURL = ["curl", "-q", "--proto", "=https", "-fsS", "--retry", "3", "--connect-timeout", "25"]


def output(*args):
    return subprocess.check_output(args).decode("utf-8-sig").strip()


def get(url):
    return output(*CURL, "-L", "--max-time", "90", url)


def github(path):
    return output("gh", "api", path, "-H", "Accept: application/vnd.github.raw+json")


def latest_version(names):
    return max((v for v in names if re.fullmatch(r"\d+(?:\.\d+)+", v)),
               key=lambda v: tuple(map(int, v.split("."))))


def manifest(product, version=None):
    path = "repos/microsoft/winget-pkgs/contents/manifests/" + product[0].lower() + "/" + product.replace(".", "/")
    if not version:
        version = latest_version(i["name"] for i in json.loads(github(path)))
    data = yaml.safe_load(github(f"{path}/{version}/{product}.installer.yaml"))
    if data["PackageIdentifier"] != product or str(data["PackageVersion"]) != version:
        raise ValueError(f"Unexpected manifest: {product} {version}")
    return data


def winget_asset(data, arch, host, suffix):
    for item in data["Installers"]:
        url = item["InstallerUrl"]
        if item["Architecture"] == arch and url.endswith(suffix) and urlparse(url).hostname == host:
            return url, item["InstallerSha256"].lower()
    raise ValueError(f"No trusted installer for {arch} at {host}")


def desktop_url(arch):
    url = output(*CURL, "--max-time", "60", "-o", os.devnull, "-w", "%{redirect_url}",
                 f"https://claude.ai/api/desktop/win32/{arch}/msix/latest/redirect").splitlines()[-1]
    if not re.fullmatch(rf"https://downloads\.claude\.ai/releases/win32/{arch}/[0-9.]+/[^/]+\.msix", url):
        raise ValueError(f"Unexpected Desktop redirect: {url}")
    return url


def npm_asset(package, version):
    data = json.loads(get(f"https://registry.npmjs.org/{package.replace('/', '%2f')}/{version}"))
    if data["name"] != package or data["version"] != version:
        raise ValueError(package)
    algo, encoded = data["dist"]["integrity"].split("-", 1)
    if algo != "sha512":
        raise ValueError(package)
    filename = package.split("/")[-1]
    return (f"https://registry.npmmirror.com/{package}/-/{filename}-{version}.tgz",
            base64.b64decode(encoded, validate=True).hex())


def resolve(arches):
    node = next(r for r in json.loads(get("https://nodejs.org/dist/index.json")) if r["lts"])
    nv = node["version"]
    sums = {line.split()[1]: line.split()[0] for line in
            get(f"https://nodejs.org/dist/{nv}/SHASUMS256.txt").splitlines() if line.strip()}
    cli = json.loads(get("https://registry.npmjs.org/@anthropic-ai%2fclaude-code/latest"))
    npm = json.loads(get("https://registry.npmjs.org/npm/latest"))["version"]
    npm_package = npm_asset("npm", npm)
    cc = json.loads(github("repos/farion1231/cc-switch/releases/latest"))
    tag = cc["tag_name"]
    if cc["prerelease"] or cc["draft"] or not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
        raise ValueError(tag)
    edge = manifest("Microsoft.EdgeWebView2Runtime")
    desktop = manifest("Anthropic.Claude", desktop_url(arches[0]).split("/")[-2])
    versions = dict(Node=nv, npm=npm, CLI=cli["version"], Desktop=desktop["PackageVersion"],
                    WebView2=edge["PackageVersion"], CCSwitch=tag)
    print(versions, flush=True)
    plans = {}
    for arch in arches:
        msix = winget_asset(desktop, arch, "downloads.claude.ai", ".msix")
        if desktop_url(arch) != msix[0]:
            raise ValueError("Desktop release changed or WinGet hash not yet available")
        filename = f"CC-Switch-{tag}-Windows" + ("-arm64" if arch == "arm64" else "") + ".msi"
        cc_asset = next(a for a in cc["assets"] if a["name"] == filename)
        cc_url = f"https://github.com/farion1231/cc-switch/releases/download/{tag}/{filename}"
        if cc_asset["browser_download_url"] != cc_url or not cc_asset["digest"].startswith("sha256:"):
            raise ValueError(filename)
        node_file = f"node-{nv}-{arch}.msi"
        package = f"@anthropic-ai/claude-code-win32-{arch}"
        if cli["optionalDependencies"][package] != cli["version"]:
            raise ValueError(package)
        plans[arch] = {
            "Claude.msix": msix,
            "WebView2.exe": winget_asset(edge, arch, "msedge.sf.dl.delivery.mp.microsoft.com", ".exe"),
            "CC-latest.msi": (cc_url, cc_asset["digest"][7:]),
            "Node.msi": (f"https://npmmirror.com/mirrors/node/{nv}/{node_file}", sums[node_file]),
            "npm.tgz": npm_package,
            "cli.tgz": npm_asset(package, cli["version"]),
        }
    return versions, plans


def digest(path, algo="sha256"):
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, algo).hexdigest()


def verify(path, expected):
    if not re.fullmatch(r"[0-9a-f]{64}([0-9a-f]{64})?", expected):
        raise ValueError("Missing or invalid checksum")
    if digest(path, "sha512" if len(expected) == 128 else "sha256") != expected:
        raise ValueError(f"Checksum mismatch: {path}")


def fetch(job):
    target, (url, expected) = job
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.is_file():
        try:
            verify(target, expected)
            return
        except ValueError:
            pass
    temp = target.with_suffix(".download")
    subprocess.run([*CURL, "-L", "--retry-all-errors", "--max-time", "1800",
                    "-o", str(temp), url], check=True)
    verify(temp, expected)
    temp.replace(target)
    print("Verified", target.name, flush=True)


def assemble(arch, versions, plan):
    folder = ROOT / "packages" / arch
    for name, (_, checksum) in plan.items():
        verify(folder / name, checksum)
    with zipfile.ZipFile(folder / "Claude.msix") as msix:
        xml = ElementTree.fromstring(msix.read("AppxManifest.xml"))
        identity = xml.find("{*}Identity")
        if (identity.get("Name") != "Claude" or identity.get("ProcessorArchitecture") != arch
                or identity.get("Version") != versions["Desktop"] + ".0"
                or xml.findall(".//{*}PackageDependency")):
            raise ValueError("Check new Desktop architecture, version or offline dependencies")
        minimum = max(int(e.get("MinVersion").split(".")[2])
                      for e in xml.findall(".//{*}TargetDeviceFamily"))
    # This MSI's bootstrapper must stay disabled once the standalone runtime is verified.
    if b"NOT(REMOVE OR WVRTINSTALLED)" not in (folder / "CC-latest.msi").read_bytes():
        raise ValueError("Review CC Switch WebView2 bootstrap condition before packaging")
    with tarfile.open(folder / "cli.tgz") as archive:
        for member in ("claude.exe", "LICENSE.md"):
            item = archive.getmember("package/" + member)
            if not item.isfile():
                raise ValueError(member)
            with archive.extractfile(item) as src, (folder / member).open("wb") as dst:
                shutil.copyfileobj(src, dst)
    names = [n for n in plan if n != "cli.tgz"] + ["claude.exe"]
    data = dict(Arch=arch, MinimumBuild=minimum, Versions=versions,
                Hashes={n: digest(folder / n) for n in names})
    script = (ROOT / "install-claude.ps1").read_text(encoding="utf-8-sig")
    if script.count("__BUNDLE_JSON__") != 1:
        raise ValueError("Missing bundle marker")
    script = script.replace("__BUNDLE_JSON__", json.dumps(data, indent=2))
    output_dir = ROOT / "dist"
    output_dir.mkdir(exist_ok=True)
    target = output_dir / f"Claude-Windows-{arch}.zip"
    temp = target.with_suffix(".partial")
    with zipfile.ZipFile(temp, "w") as z:
        z.writestr("SETUP.bat", (ROOT / "SETUP.bat").read_text(encoding="ascii").replace("\n", "\r\n"))
        z.writestr("install-claude.ps1", script.encode("utf-8-sig"))
        z.writestr("versions.json", json.dumps(versions, indent=2))
        for name in names + ["LICENSE.md"]:
            compression = zipfile.ZIP_DEFLATED if name == "claude.exe" else zipfile.ZIP_STORED
            z.write(folder / name, "files/" + name, compress_type=compression, compresslevel=1)
    with zipfile.ZipFile(temp) as z:
        for name, checksum in data["Hashes"].items():
            with z.open("files/" + name) as stream:
                if hashlib.file_digest(stream, "sha256").hexdigest() != checksum:
                    raise ValueError(name)
    temp.replace(target)
    line = f"{digest(target)}  {target.name}"
    target.with_suffix(".zip.sha256").write_text(line + "\n", encoding="ascii")
    print(line, flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--arch", choices=ARCHES)
    args = parser.parse_args()
    arches = [args.arch] if args.arch else ARCHES
    versions, plans = resolve(arches)
    jobs = [(ROOT / "packages" / a / name, entry)
            for a in arches for name, entry in plans[a].items()]
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(fetch, jobs))
    for arch in arches:
        assemble(arch, versions, plans[arch])


if __name__ == "__main__":
    main()
