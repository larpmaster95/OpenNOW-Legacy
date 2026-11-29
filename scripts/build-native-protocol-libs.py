#!/usr/bin/env python3
"""Build the pinned NVST protocol libraries for iOS 12 ARM64 devices."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tarfile
import urllib.request

OPENSSL_VERSION = "3.5.8"
OPENSSL_SHA256 = "a8f84a39918ec6415ce765d9b429d313ba97b8143169c172e734b9514464f5b2"
OPUS_VERSION = "1.5.2"
OPUS_SHA256 = "65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1"
SCTP_REVISION = "07f871bda23943c43c9e74cc54f25130459de830"


def run(args, cwd=None):
    subprocess.run([str(a) for a in args], cwd=cwd, check=True)


def framework(name, binary, headers, target, platform):
    bundle = target / (name + ".framework")
    if bundle.exists():
        shutil.rmtree(bundle)
    (bundle / "Modules").mkdir(parents=True)
    shutil.copytree(headers, bundle / "Headers")
    # Validate actual Mach-O object deployment targets, not merely framework metadata.
    load_commands = subprocess.check_output(["xcrun", "otool", "-l", str(binary)], text=True)
    targets = re.findall(r"cmd LC_BUILD_VERSION\s+cmdsize \d+\s+platform \S+\s+minos ([0-9.]+)", load_commands)
    targets += re.findall(r"cmd LC_VERSION_MIN_IPHONEOS\s+cmdsize \d+\s+version ([0-9.]+)", load_commands)
    if not targets or any(tuple(map(int, t.split("."))) > (12, 0) + (0,) * max(0, len(t.split("."))-2) for t in targets):
        raise RuntimeError(f"{name}: missing or incompatible iOS 12 deployment metadata")
    shutil.copy2(binary, bundle / name)
    if name == "OpenSSL":
        (bundle / "Headers/OpenSSL.h").write_text(
            "#include <openssl/ssl.h>\n#include <openssl/err.h>\n"
            "#include <openssl/x509.h>\n#include <openssl/rand.h>\n"
            "#include <openssl/evp.h>\n#include <openssl/hmac.h>\n#include <openssl/sha.h>\n#include <openssl/crypto.h>\n")
    header = {"OpenSSL": "OpenSSL.h", "usrsctp": "usrsctp.h", "LegacyOpus": "opus.h"}[name]
    (bundle / "Modules/module.modulemap").write_text(
        f'framework module {name} {{\n umbrella header "{header}"\n export *\n module * {{ export * }}\n}}\n')
    with (bundle / "Info.plist").open("wb") as out:
        plistlib.dump({
            "CFBundleExecutable": name,
            "CFBundleIdentifier": "com.opencloudgaming.nvst." + name.lower(),
            "CFBundleName": name,
            "CFBundlePackageType": "FMWK",
            "CFBundleShortVersionString": {"OpenSSL": OPENSSL_VERSION, "usrsctp": "0.9.5", "LegacyOpus": OPUS_VERSION}[name],
            "CFBundleVersion": "1",
            "CFBundleSupportedPlatforms": [platform],
            "MinimumOSVersion": "12.0",
        }, out)
    return bundle


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cmake", default="cmake")
    parser.add_argument("--jobs", type=int, default=4)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    work = root / "Build/native-dependencies"
    output = root / "Frameworks"
    work.mkdir(parents=True, exist_ok=True)
    archive = work / f"openssl-{OPENSSL_VERSION}.tar.gz"
    if not archive.exists():
        urllib.request.urlretrieve(
            f"https://github.com/openssl/openssl/releases/download/openssl-{OPENSSL_VERSION}/{archive.name}", archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != OPENSSL_SHA256:
        raise RuntimeError("OpenSSL source archive checksum mismatch")
    source = work / f"openssl-{OPENSSL_VERSION}"
    if not source.exists():
        with tarfile.open(archive) as contents:
            for member in contents.getmembers():
                path = (work / member.name).resolve()
                if work.resolve() not in path.parents or member.issym() or member.islnk():
                    raise RuntimeError("Unsafe source archive member")
            contents.extractall(work)
    sctp = work / "usrsctp"
    if not sctp.exists():
        run(["git", "clone", "--depth", "1", "--branch", "0.9.5.0",
             "https://github.com/sctplab/usrsctp.git", sctp])
    revision = subprocess.check_output(["git", "-C", str(sctp), "rev-parse", "HEAD"], text=True).strip()
    if revision != SCTP_REVISION:
        raise RuntimeError("usrsctp source revision mismatch")
    run(["git", "-C", sctp, "diff", "--exit-code", "HEAD", "--", "usrsctplib", "CMakeLists.txt"])
    opus_archive = work / f"opus-{OPUS_VERSION}.tar.gz"
    if not opus_archive.exists():
        urllib.request.urlretrieve(f"https://downloads.xiph.org/releases/opus/{opus_archive.name}", opus_archive)
    if hashlib.sha256(opus_archive.read_bytes()).hexdigest() != OPUS_SHA256:
        raise RuntimeError("Opus source archive checksum mismatch")
    opus_source = work / f"opus-{OPUS_VERSION}"
    if not opus_source.exists():
        with tarfile.open(opus_archive) as contents:
            for member in contents.getmembers():
                path = (work / member.name).resolve()
                if work.resolve() not in path.parents or member.issym() or member.islnk():
                    raise RuntimeError("Unsafe Opus archive member")
            contents.extractall(work)
    bundles = {"OpenSSL": [], "usrsctp": [], "LegacyOpus": []}
    for sdk, configure, minimum, platform in [
        ("iphoneos", "ios64-xcrun", "-miphoneos-version-min=12.0", "iPhoneOS"),
    ]:
        sdk_path = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
        build = work / ("openssl-" + sdk)
        build.mkdir(exist_ok=True)
        stage = work / ("stage-" + sdk)
        run(["perl", source / "Configure", configure, "no-shared", "no-tests", "no-apps",
             "no-module", "no-engine", "--libdir=lib", "--prefix=" + str(stage), minimum,
             "-isysroot", sdk_path], cwd=build)
        run(["make", "-j" + str(max(1, args.jobs))], cwd=build)
        run(["make", "install_sw"], cwd=build)
        combined = stage / "libOpenSSL.a"
        run(["xcrun", "libtool", "-static", "-o", combined,
             stage / "lib/libssl.a", stage / "lib/libcrypto.a"])
        bundles["OpenSSL"].append(framework("OpenSSL", combined, stage / "include", stage, platform))
        sctp_build = work / ("sctp-" + sdk)
        run([args.cmake, "-S", sctp, "-B", sctp_build, "-G", "Unix Makefiles",
             "-DCMAKE_SYSTEM_NAME=iOS", "-DCMAKE_OSX_SYSROOT=" + sdk_path,
             "-DCMAKE_OSX_ARCHITECTURES=arm64", "-DCMAKE_OSX_DEPLOYMENT_TARGET=12.0",
             "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
             "-DCMAKE_C_FLAGS_RELEASE=-O3 -DNDEBUG -Wno-unused-but-set-variable -Wno-strict-prototypes",
             "-Dsctp_build_programs=OFF", "-Dsctp_build_shared_lib=OFF", "-Dsctp_debug=OFF",
             "-Dsctp_inet=OFF", "-Dsctp_inet6=OFF",
             "-Dsctp_werror=OFF"])
        run([args.cmake, "--build", sctp_build, "--parallel", str(max(1, args.jobs))])
        sctp_headers = stage / "sctp-headers"
        sctp_headers.mkdir(exist_ok=True)
        shutil.copy2(sctp / "usrsctplib/usrsctp.h", sctp_headers / "usrsctp.h")
        binaries = list(sctp_build.rglob("libusrsctp.a"))
        if len(binaries) != 1:
            raise RuntimeError("Expected one usrsctp archive")
        bundles["usrsctp"].append(framework("usrsctp", binaries[0], sctp_headers, stage, platform))
        opus_build = work / ("opus-" + sdk)
        run([args.cmake, "-S", opus_source, "-B", opus_build, "-G", "Unix Makefiles",
             "-DCMAKE_SYSTEM_NAME=iOS", "-DCMAKE_OSX_SYSROOT=" + sdk_path,
             "-DCMAKE_OSX_ARCHITECTURES=arm64", "-DCMAKE_OSX_DEPLOYMENT_TARGET=12.0",
             "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_C_VISIBILITY_PRESET=hidden",
             "-DBUILD_SHARED_LIBS=OFF", "-DOPUS_BUILD_SHARED_LIBRARY=OFF",
             "-DOPUS_BUILD_TESTING=OFF", "-DOPUS_BUILD_PROGRAMS=OFF"])
        run([args.cmake, "--build", opus_build, "--target", "opus", "--parallel", str(max(1, args.jobs))])
        opus_binaries = list(opus_build.rglob("libopus.a"))
        if len(opus_binaries) != 1:
            raise RuntimeError("Expected one static libopus archive")
        bundles["LegacyOpus"].append(framework("LegacyOpus", opus_binaries[0], opus_source / "include", stage, platform))
        # Preserve dependency notices alongside the generated libraries.
        notices = root / "ThirdParty" / "GeneratedLicenses"
        notices.mkdir(parents=True, exist_ok=True)
        shutil.copy2(opus_source / "COPYING", notices / "Opus-COPYING.txt")
        for filename in ("LICENSE.txt", "LICENSE"):
            if (source / filename).is_file():
                shutil.copy2(source / filename, notices / "OpenSSL-LICENSE.txt")
                break
        shutil.copy2(sctp / "LICENSE.md", notices / "usrsctp-LICENSE.md") if (sctp / "LICENSE.md").exists() else None
    for name, slices in bundles.items():
        destination = output / (name + ".xcframework")
        if destination.exists():
            shutil.rmtree(destination)
        run(["xcodebuild", "-create-xcframework", "-framework", slices[0],
             "-output", destination])
        print("Built", destination, flush=True)


if __name__ == "__main__":
    main()
