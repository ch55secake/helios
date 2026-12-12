import re
import sys


def next_version(tags, override=""):
    pattern = r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}"
    versions = [tuple(map(int, tag[1:].split("."))) for tag in tags
                if re.fullmatch("v" + pattern, tag)]
    latest = max(versions, default=None)
    if override:
        if not re.fullmatch(pattern, override) or (
            latest and tuple(map(int, override.split("."))) <= latest
        ):
            raise ValueError("Expected a higher major.minor.patch version")
        return override
    if not latest:
        return "0.1.0"
    major, minor, patch = latest
    return f"{major}.{minor}.{patch + 1}"


if __name__ == "__main__":
    print(next_version(sys.stdin.read().splitlines(), sys.argv[1]))
