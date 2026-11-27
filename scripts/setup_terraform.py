"""Install pinned Terraform in a writable Actions directory without system packages."""

import hashlib
import io
import os
import platform
import urllib.request
import zipfile
from pathlib import Path

VERSION = "1.12.2"
# https://releases.hashicorp.com/terraform/1.12.2/terraform_1.12.2_SHA256SUMS
CHECKSUMS = {
    "aarch64": (
        "arm64",
        "f8a0347dc5e68e6d60a9fa2db361762e7943ed084a773f28a981d988ceb6fdc9",
    ),
    "x86_64": (
        "amd64",
        "1eaed12ca41fcfe094da3d76a7e9aa0639ad3409c43be0103ee9f5a1ff4b7437",
    ),
}


def install():
    if platform.system() != "Linux" or platform.machine() not in CHECKSUMS:
        raise ValueError("Terraform CI installation requires Linux ARM64 or AMD64")
    architecture, expected = CHECKSUMS[platform.machine()]
    url = f"https://releases.hashicorp.com/terraform/{VERSION}/terraform_{VERSION}_linux_{architecture}.zip"
    print(f"Downloading {url}", flush=True)
    # The URL uses a fixed HTTPS origin and a pinned release.
    with urllib.request.urlopen(url, timeout=60) as response:  # nosec B310
        archive = response.read()
    if hashlib.sha256(archive).hexdigest() != expected:
        raise ValueError("Terraform release checksum mismatch")
    directory = Path(os.environ["RUNNER_TEMP"]) / f"terraform-{VERSION}"
    with zipfile.ZipFile(io.BytesIO(archive)) as package:
        binary = package.read("terraform")
    directory.mkdir(exist_ok=True)
    executable = directory / "terraform"
    executable.write_bytes(binary)
    executable.chmod(0o755)
    with Path(os.environ["GITHUB_PATH"]).open("a") as path:
        path.write(f"{directory}\n")
    print(
        f"Installed verified Terraform {VERSION} ({architecture}) in {directory}",
        flush=True,
    )


if __name__ == "__main__":
    install()
