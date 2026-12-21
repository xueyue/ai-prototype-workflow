"""Preview design sources offline or load a primary source and an optional public skill."""

import argparse
from contextlib import ExitStack
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import tempfile
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
TEMPLATE = {
    "fetchUrl": "git@example.invalid:your-org/design-system-playbook.git",
    "ref": "refs/tags/v1.0.0",
    "commit": "0" * 40,
}


def unique_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate JSON key")
        result[key] = value
    return result


def read_json(path):
    data = json.loads(path.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_keys)
    if not isinstance(data, dict):
        raise ValueError(f"expected a JSON object in {path}")
    return data


def safe_path(root, relative):
    path = (root / relative).resolve(strict=True)
    if ".git" in (part.lower() for part in path.relative_to(root).parts):
        raise ValueError(f"document points into Git metadata: {relative}")
    if not path.is_file():
        raise ValueError(f"expected a regular file: {relative}")
    return path


def require_file(root, relative):
    path = safe_path(root, relative)
    if not path.read_text(encoding="utf-8-sig").strip():
        raise ValueError(f"empty or invalid document: {relative}")
    return str(path)


def validate_source(source):
    url, sha = source["fetchUrl"], source["commit"]
    if (not url or url != url.strip() or url.startswith("-") or "example.invalid" in url.lower()
            or re.search(r"[\x00-\x1f?#]|^[\w-]+::", url)):
        raise ValueError("invalid or incomplete Playbook URL")
    if "://" in url:
        parts = urlsplit(url)
        if (parts.scheme not in ("https", "http", "ssh", "git", "file")
                or not parts.path.strip("/") or (parts.scheme != "file" and not parts.hostname)
                or any(c.isspace() for c in url) or parts.password is not None
                or (parts.username is not None and parts.scheme != "ssh")):
            raise ValueError("invalid Git URL or embedded credentials")
        if parts.port == 0:
            raise ValueError("invalid Git port")
    elif not (Path(url).is_absolute() or url.startswith(("./", "../"))
              or re.fullmatch(r"(?:[\w.-]+@)?[\w.-]+:.+", url)):
        raise ValueError("expected a Git URL, SSH address or local path")
    if not re.fullmatch("[0-9a-f]{40}", sha) or sha == "0" * 40:
        raise ValueError("expected a full, nonzero lowercase commit SHA")


def check_entry(entry):
    if (PurePosixPath(entry).name != "SKILL.md"
            or re.search(r"[:\\\x00-\x1f]", entry)
            or any(part.lower() in ("", ".", "..", ".git") for part in entry.split("/"))):
        raise ValueError(f"unsafe or invalid entry point: {entry}")


def custom_plan(lock, scenarios):
    if type(lock["schemaVersion"]) is not int or lock["schemaVersion"] != 1:
        raise ValueError("unsupported lock schema")
    source = lock["source"]
    groups = lock["entrypoints"]
    if not isinstance(groups, dict) or not groups.get("always"):
        raise ValueError("missing entrypoints.always")
    for group, paths in groups.items():
        if not isinstance(paths, list):
            raise ValueError(f"invalid entry points: {group}")
        for path in paths:
            check_entry(path)
    if source == TEMPLATE:
        if scenarios:
            raise ValueError("--scenario requires a configured custom Playbook")
        return None
    validate_source(source)
    ref = source["ref"]
    if not re.fullmatch(r"refs/(heads|tags)/.+", ref) or subprocess.run(
            ["git", "check-ref-format", ref], capture_output=True).returncode:
        raise ValueError("invalid branch or tag ref")
    entries = []
    for group in ["always", *scenarios]:
        paths = groups[group]
        if not paths:
            raise ValueError(f"missing required entry points: {group}")
        for path in paths:
            if path not in entries:
                entries.append(path)
    return dict(mode="custom", ref=ref, commit=source["commit"], entries=entries)


def project_json(project, name):
    if not os.path.lexists(project / name):
        return {}
    return read_json(safe_path(project, name))


def detect(project):
    data = project_json(project, "package.json")
    deps = set()
    for name in ("dependencies", "devDependencies", "peerDependencies", "optionalDependencies"):
        packages = data.get(name, {})
        if not isinstance(packages, dict):
            raise ValueError(f"invalid package.json field: {name}")
        deps.update(packages)
    config = project_json(project, "components.json")
    if "$schema" in config:
        shadcn = urlsplit(config["$schema"]).hostname == "ui.shadcn.com"
    else:
        shadcn = all(isinstance(config.get(key), dict) for key in ("aliases", "tailwind"))
    if shadcn and "antd" in deps:
        raise ValueError("both component libraries detected; select --public for this screen")
    if shadcn:
        return "shadcn"
    return "ant-design" if "antd" in deps else "ui-ux-pro-max"


def resolve(project, public=None, scenarios=()):
    lock = read_json(safe_path(ROOT, "playbook/lock.json"))
    primary = custom_plan(lock, scenarios)
    if not primary:
        for relative in ("DESIGN.md", ".stitch/DESIGN.md"):
            if os.path.lexists(project / relative):
                primary = dict(mode="local", entries=[require_file(project, relative)])
                break
    # Keep fetch URLs out of the JSON result. Schedule primary verification first.
    downloads = []
    if primary:
        if primary["mode"] == "custom":
            downloads.append((primary, lock["source"]["fetchUrl"]))
        if public is None:
            return primary, downloads
    key = detect(project) if public is None else public
    registry = read_json(safe_path(ROOT, "playbook/public-skills.json"))
    if key not in registry:
        raise ValueError("unknown public Skill, choose from " + ", ".join(registry))
    spec = registry[key]
    validate_source(spec)
    entry = spec["entrypoint"]
    check_entry(entry)
    if (not re.fullmatch(r"https://github\.com/[a-zA-Z0-9][a-zA-Z0-9-]*/[a-zA-Z0-9_.-]+\.git", spec["fetchUrl"])
            or not re.fullmatch(r"[\w./-]+/SKILL\.md", entry)):
        raise ValueError("invalid public repository or directory")
    plan = dict(mode="public", skill=key, commit=spec["commit"], entries=[entry])
    if primary:
        plan["supplementTo"] = primary["mode"]
        plan["primary"] = primary
    downloads.append((plan, spec["fetchUrl"]))
    return plan, downloads


def load_one(project, plan, url, cleanup):
    temp_base = Path(tempfile.gettempdir()).resolve()
    if project == temp_base or project in temp_base.parents:
        raise ValueError("choose a temporary directory outside the project")
    args = [url, plan.get("ref", "@public"), plan["commit"]]
    if plan["mode"] == "public":
        args.append(str(PurePosixPath(plan["entries"][0]).parent))
    script = ROOT / "scripts/fetch-pinned-skill"
    if os.name == "nt":
        command = ["powershell.exe", "-NoProfile", "-NonInteractive", "-File", str(script) + ".ps1"]
    else:
        command = ["sh", str(script) + ".sh"]
    result = subprocess.run(command + args, cwd=project, stdout=subprocess.PIPE, encoding="utf-8")
    if result.returncode:
        raise ValueError(f"loader failed (exit {result.returncode})")
    checkout = Path(result.stdout.strip()).resolve(strict=True)
    temp = checkout.parent
    if (checkout.name != "source" or not temp.name.startswith("ai-prototype-workflow.")
            or temp.parent not in (temp_base, Path("/tmp").resolve())
            or project == temp or project in temp.parents or temp in project.parents):
        raise ValueError(f"unexpected temporary path, inspect manually: {checkout}")
    cleanup.callback(shutil.rmtree, temp)
    head = (checkout / ".git/HEAD").read_text(encoding="ascii").strip()
    if head != plan["commit"]:
        raise ValueError("checkout HEAD mismatch")
    plan["entries"] = [require_file(checkout, path) for path in plan["entries"]]
    plan["checkout"] = str(checkout)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, default=Path.cwd())
    parser.add_argument("--public", metavar="ID", help="select one public Skill for this stage")
    parser.add_argument("--scenario", action="append", default=[], help="additional custom entry group")
    parser.add_argument("--fetch", action="store_true", help="load and verify, not just plan")
    args = parser.parse_args()
    try:
        project = args.project.resolve(strict=True)
        if not project.is_dir():
            raise ValueError("project must be a directory")
        plan, downloads = resolve(project, args.public, args.scenario)
        with ExitStack() as cleanup:
            if args.fetch:
                for selection, url in downloads:
                    load_one(project, selection, url, cleanup)
            print(json.dumps(plan, indent=2), flush=True)
            # The caller owns the verified directories only after successful output.
            cleanup.pop_all()
    except (ValueError, OSError, KeyError, AttributeError, TypeError, RuntimeError) as error:
        parser.exit(1, f"workflow: {error}\n")


if __name__ == "__main__":
    main()
