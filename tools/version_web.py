"""Fingerprint Flutter's JavaScript entry point after a release build."""

from hashlib import sha256
from pathlib import Path


def version_web(directory):
    script = directory / "main.dart.js"
    bootstrap = directory / "flutter_bootstrap.js"
    source = bootstrap.read_text()
    if '"main.dart.js"' not in source:
        raise ValueError("Unexpected Flutter bootstrap configuration")
    name = f"main.{sha256(script.read_bytes()).hexdigest()}.js"
    script.rename(directory / name)
    bootstrap.write_text(source.replace('"main.dart.js"', f'"{name}"'))


if __name__ == "__main__":
    version_web(Path(__file__).resolve().parents[1] / "mobile/build/web")
