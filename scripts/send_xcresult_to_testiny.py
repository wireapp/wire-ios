#!/usr/bin/env python3

"""
Upload XCUITest results to Testiny via REST API.

How it works
- Reads .xcresult bundles sequentially and uploads each to the same run
- Bundles represent independent test executions, not ordered retry attempts
- Across bundles, FAILED takes precedence over PASSED, SKIPPED, and NOTRUN
- Retry attempts inside a bundle or JUnit report use the final attempt
- Retries split across separate bundles are not supported
- Extracts Testiny case IDs from test names using the pattern: _TC_<id>[_<id>...]
  Examples:
    test_Login_TC_1234()            -> TC-1234
    test_Login_TC_1234_1111_2222()  -> TC-1234, TC-1111, TC-2222
- Finds a Testiny test run by title and updates the matching test cases with PASSED/FAILED/SKIPPED

Usage
  python3 send_xcresult_to_testiny.py --xcresult <path>.xcresult --run-name "My Run" [--require-existing-run]

Environment
  TESTINY_API_KEY     Required. Testiny API key.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from typing import List, Dict

TESTINY_BASE_URL = "https://app.testiny.io/api/v1"
TESTINY_API_KEY = os.environ.get("TESTINY_API_KEY")
PROJECT_FIELD: Dict = {"project_id": 7} #IOS

@dataclass
class FlatTest:
    name: str
    status: str
    tc_keys: List[str] = field(default_factory=list)

@dataclass
class PendingResult:
    run_id: int
    test_case_id: int
    status: str


class TestinyAPIError(RuntimeError):
    """A Testiny API call failed. `status` is the HTTP status, or None for network errors."""

    def __init__(self, message: str, status: int | None = None):
        super().__init__(message)
        self.status = status


# The first `_TC_` marks where the ID chain starts, so digits earlier in the name
# (test_2FA_TC_1234) are never read as case IDs.
TC_CHAIN_START_RE = re.compile(r'_TC_+(?=\d)', re.IGNORECASE)
# One `<id>` link of the chain, with an optional repeated `TC_` prefix.
TC_ID_RE = re.compile(r'(?:TC_+)?(\d+)(?:_+|$)', re.IGNORECASE)


def extract_tc_keys(test_name: str) -> List[str]:
    """
    Extract all TC IDs from function name.

    Only the leading ID chain is read: scanning stops at the first segment that is
    not an ID, so trailing text (test_TC_1234_retry_2) never yields a bogus TC-2.
    Supports:
        test_TC_1234
        test_TC_1234_1111_2222
        test_TC_1234_TC_1111_TC_2222
        test_TC_1234_TC__1111
    """
    name = test_name.strip().rstrip("()")
    chain_start = TC_CHAIN_START_RE.search(name)
    if chain_start is None:
        return []

    chain = name[chain_start.end():]
    seen = set()
    keys: List[str] = []
    pos = 0
    while pos < len(chain):
        match = TC_ID_RE.match(chain, pos)
        if match is None:
            break
        tc_id = match.group(1)
        if tc_id not in seen:
            seen.add(tc_id)
            keys.append(f"TC-{tc_id}")
        pos = match.end()

    if pos < len(chain):
        print(f"[WARN] Ignoring trailing text '{chain[pos:]}' in test name '{test_name}'")

    return keys


STATUS_MAP = {
    "Success": "PASSED",
    "Failure": "FAILED",
    "Skipped": "SKIPPED",
    "Expected Failure": "FAILED",
    "Error": "FAILED",
    "Passed": "PASSED",
    "Failed": "FAILED",
    "passed": "PASSED",
    "failed": "FAILED",
    "skipped": "SKIPPED",
    "error": "FAILED",
}



def map_status(raw: str) -> str:
    status = STATUS_MAP.get(raw)
    if status is None:
        print(f"[WARN] Unrecognised test status '{raw}', defaulting to NOTRUN")
        return "NOTRUN"
    return status

def execute_xcresulttool(*args: str, path: str) -> dict:
    r = subprocess.run(
        ["/usr/bin/xcrun", "xcresulttool", *args, "--path", os.path.abspath(path)],
        capture_output=True,
        text=True,
        timeout=120,
    )
    if r.returncode != 0:
        raise RuntimeError(f"xcresulttool error:\n{r.stderr.strip()}")
    return json.loads(r.stdout)

def final_test_result(node: dict) -> str:
    raw = node.get("result", "unknown")
    runs = [
        child for child in node.get("children", [])
        if child.get("nodeType") in ("Repetition", "Test Case Run")
    ]
    if runs:
        raw = runs[-1].get("result", raw)
    return raw.strip().title() if isinstance(raw, str) else str(raw)

def collect_test_nodes_new_api(root: dict, tests: list):
    stack = [root]
    while stack:
        node = stack.pop()
        if not isinstance(node, dict):
            continue
        if node.get("nodeType") == "Test Case":
            name = node.get("name", "").rstrip("()")
            result = final_test_result(node)
            tests.append({"name": name, "status": result})
        stack.extend(node.get("children", []))


def parse_xcresult_new_api(path: str) -> List[FlatTest]:
    print("[INFO] Using Xcode 16+ xcresulttool API")
    data = execute_xcresulttool("get", "test-results", "tests", path=path)
    raw = []
    for node in data.get("testNodes", []):
        collect_test_nodes_new_api(node, raw)
    return build_flat_test_models(raw)


def collect_test_nodes_legacy(root, tests):
    stack = [root]
    while stack:
        node = stack.pop()
        if isinstance(node, list):
            stack.extend(node)
            continue
        if not isinstance(node, dict):
            continue
        if node.get("_type", {}).get("_name") == "ActionTestMetadata":
            identifier = node.get("identifier", {}).get("_value", "")
            status = node.get("testStatus", {}).get("_value", "")
            if identifier:
                func = identifier.split("/")[-1].rstrip("()")
                tests.append({"name": func, "status": status})
        stack.extend(
            v for k, v in node.items()
            if k not in ("_type", "_value") and isinstance(v, (dict, list))
        )

def parse_xcresult_legacy(path: str) -> List[FlatTest]:
    print("[INFO] Using legacy xcresulttool API")
    top = execute_xcresulttool("get", "--legacy", "--format", "json", path=path)

    raw = []
    collect_test_nodes_legacy(top, raw)
    return build_flat_test_models(raw)

def parse_xcresult(path: str) -> List[FlatTest]:
    print(f"[INFO] Parsing XCResult: {path}")

    probe = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", "--help"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=30,
    )

    if probe.returncode == 0:
        # Legacy parsing cannot preserve retry order. Do not upload potentially incorrect results.
        return parse_xcresult_new_api(path)

    return parse_xcresult_legacy(path)


def parse_junit_xml(path: str) -> List[FlatTest]:
    print(f"[INFO] Parsing JUnit XML: {path}")
    tree = ET.parse(path)
    root = tree.getroot()

    raw = {}
    for tc in root.iter("testcase"):
        name = tc.get("name", "").rstrip("()")
        if tc.find("failure") is not None or tc.find("error") is not None:
            status = "Failure"
        elif tc.find("skipped") is not None:
            status = "Skipped"
        else:
            status = "Success"
        raw[(tc.get("classname", ""), name)] = {"name": name, "status": status}

    return build_flat_test_models(list(raw.values()))


def build_flat_test_models(raw: list) -> List[FlatTest]:
    return [
        FlatTest(
            name=t["name"],
            status=t["status"],
            tc_keys=extract_tc_keys(t["name"])
        )
        for t in raw
    ]


def call_testiny_api(method: str, endpoint: str, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(
        f"{TESTINY_BASE_URL}{endpoint}",
        data=data,
        headers={"Content-Type": "application/json", "X-Api-Key": TESTINY_API_KEY},
        method=method,
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return json.loads(resp.read())
    except urllib.error.HTTPError as e:
        raise TestinyAPIError(
            f"Testiny {method} {endpoint} -> {e.code}: {e.read().decode()}",
            status=e.code,
        )
    except urllib.error.URLError as e:
        raise TestinyAPIError(f"Network error calling {endpoint}: {e.reason}")

def append_ci_summary(run_id: int, run_name: str) -> None:
    github_server = os.environ.get("GITHUB_SERVER_URL")
    github_repo = os.environ.get("GITHUB_REPOSITORY")
    github_run_id = os.environ.get("GITHUB_RUN_ID")
    github_run_number = os.environ.get("GITHUB_RUN_NUMBER")

    if not github_server or not github_repo or not github_run_id:
        return

    build_url = f"{github_server}/{github_repo}/actions/runs/{github_run_id}"

    try:
        run = call_testiny_api("GET", f"/testrun/{run_id}")
        description = run.get("description")

        try:
            doc = json.loads(description) if description else {"t": "slate", "v": 1, "c": []}
        except Exception:
            doc = {"t": "slate", "v": 1, "c": []}

        link_label = "Rerun failed tests" if os.environ.get("TESTINY_RERUN") == "true" else run_name
        if github_run_number:
            link_label += f" #{github_run_number}"
        link_label += ": "

        doc["c"].append({
            "t": "p",
            "children": [
                {"text": link_label},
                {"t": "a", "url": build_url, "children": [{"text": build_url}]},
                {"text": ""}
            ]
        })

        call_testiny_api(
            "PUT",
            f"/testrun/{run_id}?force=true",
            {"description": json.dumps(doc)}
        )

    except Exception as e:
        print(f"[WARN] Could not update Testiny run description: {e}")

# Find an existing run by the provided name
def resolve_run(title: str, require_existing: bool) -> int:
    found = call_testiny_api("POST", "/testrun/find", {"filter": {"title": title, **PROJECT_FIELD}})

    if found.get("data"):
        if len(found["data"]) > 1:
            print(f"[WARN] Multiple runs named '{title}', using the first match")
        run_id = found["data"][0]["id"]
        print(f"[OK] Found existing run '{title}' (ID {run_id})")
        return run_id

    if require_existing:
        raise RuntimeError(f"Run '{title}' not found and --require-existing-run set")

    print(f"[INFO] Creating test run '{title}'")
    run = call_testiny_api("POST", "/testrun", {"title": title, **PROJECT_FIELD})
    return run["id"]


def find_all(endpoint: str, **params):
    offset = 0
    while True:
        page = call_testiny_api("POST", f"/{endpoint}/find", {
            "filter": PROJECT_FIELD,
            "order": [{"column": "id", "order": "asc"}],
            "pagination": {"offset": offset, "limit": 200},
            **params,
        })["data"]
        if not page:
            return
        yield from page
        offset += len(page)


def case_ids_from_plan_folders(folders: list[dict]) -> set[int]:
    folder_ids = {folder["id"] for folder in folders if folder["id"] is not None}
    pending = [
        folder["id"] for folder in folders
        if folder["id"] is not None and folder.get("includeDescendants")
    ]
    if pending:
        children_by_parent = {}
        for folder in find_all("testcase-folder"):
            children_by_parent.setdefault(folder["testcase_folder_parent_id"], []).append(folder["id"])
        expanded = set()
        while pending:
            folder_id = pending.pop()
            if folder_id in expanded:
                continue
            expanded.add(folder_id)
            pending.extend(children_by_parent.get(folder_id, []))
        folder_ids.update(expanded)

    case_ids = set()
    ordered_folders = sorted(folder_ids)
    for start in range(0, len(ordered_folders), 200):
        batch = ordered_folders[start:start + 200]
        cases = find_all("testcase", idOnly=True, map={
            "entities": ["testcase", "testcase_folder"],
            "ids": [{"testcase_folder_id": folder_id} for folder_id in batch],
        })
        case_ids.update(case["id"] for case in cases)

    if any(folder["id"] is None for folder in folders):
        # Testiny uses a null folder ID for unfiled cases.
        cases = find_all("testcase", map={
            "entities": ["testcase", "testcase_folder"],
            "result": "testcase_folder",
            "optional": True,
            "idOnly": True,
        }, filter={"and": [PROJECT_FIELD, {"testcase_folder.id": None}]})
        case_ids.update(case["id"] for case in cases)

    return case_ids


def plan_case_ids(plan_id: int) -> set[int]:
    # Testiny stores plan queries separately and evaluates them against current cases.
    queries = find_all("testcase-query", map={
        "entities": ["testplan", "testcase_query"],
        "ids": {"testplan_id": plan_id},
    })
    case_ids = set()
    folders = []
    for query in queries:
        spec = query.get("query") or {}
        query_type = query["type"]
        params = {"idOnly": True}
        if query_type == "TESTCASE":
            params["ids"] = spec.get("ids", [])
            if not params["ids"]:
                continue
        elif query_type == "FILTER":
            params["filter"] = {**spec, **PROJECT_FIELD}
            # Saved filters may reference testcase_folder fields, so the alias must be joined.
            params["map"] = {
                "entities": ["testcase", "testcase_folder"],
                "result": "testcase_folder",
                "optional": True,
                "idOnly": True,
            }
        elif query_type == "TESTCASEFOLDER":
            folders.extend(spec.get("folders", []))
            continue
        else:
            raise RuntimeError(f"Unsupported Testiny plan query type: {query_type}")
        case_ids.update(case["id"] for case in find_all("testcase", **params))

    if folders:
        case_ids.update(case_ids_from_plan_folders(folders))

    if not case_ids:
        raise RuntimeError(f"Testiny plan {plan_id} has no cases")
    return case_ids


def create_testiny_run(title: str, test_plan_id: int | None, case_ids: set[int]) -> int:
    ordered_ids = sorted(case_ids)
    batches = [ordered_ids[i:i + 200] for i in range(0, len(ordered_ids), 200)]
    found = {case["id"] for batch in batches for case in find_all("testcase", ids=batch, idOnly=True)}
    if missing := case_ids - found:
        raise RuntimeError(f"Cases not found in the iOS Testiny project: {format_case_ids(missing)}")

    payload = {"title": title, **PROJECT_FIELD}
    if test_plan_id:
        payload["testplan_id"] = test_plan_id
    run_id = call_testiny_api("POST", "/testrun", payload)["id"]
    for batch in batches:
        bulk_send([PendingResult(run_id, case_id, "NOTRUN") for case_id in batch], operation="add")
    return run_id


def format_case_ids(case_ids: set[int]) -> str:
    return ",".join(map(str, sorted(case_ids)))


def find_testiny_id(tc_key: str) -> int | None:
    """
    Resolve a TC key to a Testiny test case id.

    Returns None when the case does not exist (HTTP 404). Any other failure raises,
    so a Testiny outage or a bad API key is not silently reported as "not found".
    """
    numeric = re.sub(r'^TC-', '', tc_key, flags=re.IGNORECASE)
    if not numeric.isdigit():
        return None
    try:
        tc = call_testiny_api("GET", f"/testcase/{numeric}")
    except TestinyAPIError as e:
        if e.status == 404:
            return None
        raise
    return tc.get("id")


def bulk_send(results: List[PendingResult], operation: str = "add_or_update") -> None:
    payload = [
        {
            "ids": {"testcase_id": r.test_case_id, "testrun_id": r.run_id},
            "mapped": {"result_status": r.status, "assigned_to": "OWNER"},
        }
        for r in results
    ]
    call_testiny_api("POST", f"/testrun/mapping/bulk/testcase:testrun?op={operation}", payload)


def resolve_test_cases(tests: List[FlatTest], run_id: int, case_ids: set[int]):
    results_to_upload = []
    untagged: List[str] = []
    missing: List[str] = []
    lookup_errors = 0

    for t in tests:
        if not t.tc_keys:
            untagged.append(t.name)
            continue

        status = map_status(t.status)

        for key in t.tc_keys:
            if case_ids:
                case_id = int(key.removeprefix("TC-"))
                if case_id in case_ids:
                    results_to_upload.append(PendingResult(run_id, case_id, status))
                continue

            try:
                tc_id = find_testiny_id(key)
            except TestinyAPIError as e:
                print(f"[ERROR] Lookup of {key} ({t.name}) failed: {e}", file=sys.stderr)
                lookup_errors += 1
                continue

            if tc_id is None:
                print(f"[WARN] {key} not found in Testiny ({t.name})")
                missing.append(key)
                continue

            results_to_upload.append(PendingResult(run_id, tc_id, status))

    return results_to_upload, untagged, missing, lookup_errors


def parse_args():
    p = argparse.ArgumentParser(description="Send XCUITest results to Testiny.")
    src = p.add_mutually_exclusive_group()
    src.add_argument("--xcresult", nargs="+", help="Result bundles to upload sequentially")
    src.add_argument("--junit")
    p.add_argument("--run-name")
    p.add_argument("--run-id", type=int)
    p.add_argument("--test-plan-id", type=int)
    modes = p.add_mutually_exclusive_group()
    modes.add_argument("--create-run-only", action="store_true")
    modes.add_argument("--list-plan-cases", action="store_true")
    p.add_argument("--case-ids")
    p.add_argument("--require-existing-run", action="store_true")
    args = p.parse_args()

    if args.case_ids and not re.fullmatch(r"[1-9]\d*(?:,[1-9]\d*)*", args.case_ids):
        p.error("--case-ids requires a comma-separated list of positive case IDs")
    args.case_ids = set(map(int, args.case_ids.split(","))) if args.case_ids else set()

    if args.list_plan_cases:
        if not args.test_plan_id:
            p.error("--list-plan-cases requires --test-plan-id")
    elif args.create_run_only:
        if not args.run_name or not args.case_ids or args.xcresult or args.junit or args.run_id:
            p.error("--create-run-only requires --run-name and --case-ids, and no result file")
    elif not (args.xcresult or args.junit) or not (args.run_name or args.run_id):
        p.error("upload requires a result file and either --run-name or --run-id")

    return args

def results_for_upload(tests: List[FlatTest], run_id: int, case_ids: set[int]):
    print(f"[INFO] {len(tests)} test(s) loaded")

    pending, untagged, missing, lookup_errors = resolve_test_cases(tests, run_id, case_ids)

    if untagged:
        print(f"[WARN] {len(untagged)} test(s) without a usable TC id, not reported to Testiny:")
        for name in untagged:
            print(f"         {name}")

    if missing:
        print(f"[WARN] {len(missing)} TC id(s) not found in Testiny: {', '.join(missing)}")

    # Missing cases only warn, but a lookup that failed for another reason means
    # results were dropped without anybody knowing, so fail the run.
    if lookup_errors:
        print(
            f"[ERROR] {lookup_errors} test case lookup(s) failed (not a 'not found'); "
            "those results were not uploaded",
            file=sys.stderr,
        )
    return pending, lookup_errors


def main():
    args = parse_args()

    if not TESTINY_API_KEY:
        sys.exit("TESTINY_API_KEY not set")

    if args.list_plan_cases:
        print(format_case_ids(plan_case_ids(args.test_plan_id)))
        return

    if args.create_run_only:
        print(create_testiny_run(args.run_name, args.test_plan_id, args.case_ids))
        return

    paths = sorted(set(args.xcresult)) if args.xcresult else [args.junit]
    for path in paths:
        if args.xcresult:
            if not os.path.isdir(path):
                sys.exit(f"XCResult bundle not found or not a directory: {path}")
        elif not os.path.isfile(path):
            sys.exit(f"JUnit report not found or not a file: {path}")

    run_id = args.run_id or resolve_run(args.run_name, args.require_existing_run)
    combined = {}
    uploaded = {}
    priority = {"NOTRUN": 0, "SKIPPED": 1, "PASSED": 2, "FAILED": 3}
    exit_code = 0

    for path in paths:
        try:
            tests = parse_xcresult(path) if args.xcresult else parse_junit_xml(path)
            pending, lookup_errors = results_for_upload(tests, run_id, args.case_ids)
            if lookup_errors:
                exit_code = 1

            for result in pending:
                key = result.test_case_id
                previous = combined.get(key)
                # Separate bundles have no reliable retry order. Never erase a failure.
                # A JUnit report keeps its attempts in order, so the last one wins.
                if previous is None or not args.xcresult or priority[result.status] > priority[previous.status]:
                    combined[key] = result

            changed = [result for key, result in combined.items() if uploaded.get(key) != result.status]
            if changed:
                print(f"[INFO] Sending {len(changed)} result(s) from {path}")
                bulk_send(changed, operation="update" if args.case_ids else "add_or_update")
                uploaded.update((result.test_case_id, result.status) for result in changed)
                print("[OK] Upload successful")
            else:
                print(f"[INFO] No new results to send from {path}")
        except Exception as error:
            print(f"[ERROR] Could not upload {path}: {error}", file=sys.stderr)
            exit_code = 1

    if missing := args.case_ids - uploaded.keys():
        print(f"[ERROR] No uploaded result for Testiny cases: {format_case_ids(missing)}", file=sys.stderr)
        exit_code = 1

    append_ci_summary(run_id, args.run_name)
    sys.exit(exit_code)

if __name__ == "__main__":
    main()
