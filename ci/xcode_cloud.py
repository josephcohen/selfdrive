#!/usr/bin/env python3
"""Build, test and upload the apps on Xcode Cloud, and wait for the result.

Runs in .github/workflows/ship.yml (job "App tests and TestFlight (Xcode Cloud)") when the
repository variable XCODE_CLOUD_WORKFLOW_ID is set. Starts that workflow on the branch being
shipped through the App Store Connect API (POST /v1/ciBuildRuns), then polls the run until it
completes. The workflow itself (set up once in Xcode) runs the Mac tests and archives the
iPhone and Mac apps for TestFlight; apple/ci_scripts generate the project and give the source
Xcode Cloud's build number first.

Writes build=<number> to $GITHUB_OUTPUT: Xcode Cloud's build number, which the archives carry
and the merge job records in project.yml. Exits 1 if the run fails or built another commit.

Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH, WORKFLOW_ID, BRANCH, SHA, GITHUB_OUTPUT.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

import jwt

API = "https://api.appstoreconnect.apple.com"
WAIT_MINUTES = 150


def token():
    with open(os.environ["ASC_KEY_PATH"]) as f:
        key = f.read()
    now = int(time.time())
    return jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1200, "aud": "appstoreconnect-v1"},
                      key, algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


def call(method, path, body=None, tries=4):
    url = path if path.startswith("http") else API + path
    for attempt in range(tries):
        request = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None,
                                         headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                text = response.read().decode()
                return json.loads(text) if text else {}
        except urllib.error.HTTPError as e:
            detail = e.read().decode(errors="replace")[:800]
            # A brief App Store Connect outage is retried; a refusal is not.
            if e.code >= 500 and attempt < tries - 1:
                time.sleep(20 * (attempt + 1))
                continue
            sys.exit(f"App Store Connect refused {method} {url.replace(API, '')} ({e.code}): {detail}")
        except urllib.error.URLError as e:
            if attempt < tries - 1:
                time.sleep(20 * (attempt + 1))
                continue
            sys.exit(f"Could not reach App Store Connect: {e}")


def branch_reference(workflow, branch):
    """The Xcode Cloud id of the branch, from the workflow's repository's git references."""
    repository = call("GET", f"/v1/ciWorkflows/{workflow}/repository")["data"]["id"]
    wanted = f"refs/heads/{branch}"
    url = f"/v1/scmRepositories/{repository}/gitReferences?limit=200"
    while url:
        page = call("GET", url)
        for ref in page.get("data", []):
            attributes = ref.get("attributes", {})
            if attributes.get("canonicalName") == wanted and not attributes.get("isDeleted"):
                return ref["id"]
        url = page.get("links", {}).get("next")
    sys.exit(f"Xcode Cloud does not see the branch {branch} yet. Is the repository connected to Xcode Cloud?")


def start(workflow, reference):
    body = {"data": {"type": "ciBuildRuns", "attributes": {"clean": False}, "relationships": {
        "workflow": {"data": {"type": "ciWorkflows", "id": workflow}},
        "sourceBranchOrTag": {"data": {"type": "scmGitReferences", "id": reference}}}}}
    return call("POST", "/v1/ciBuildRuns", body)["data"]


def report_actions(run_id):
    for action in call("GET", f"/v1/ciBuildRuns/{run_id}/actions").get("data", []):
        a = action.get("attributes", {})
        issues = a.get("issueCounts") or {}
        counts = ", ".join(f"{k} {v}" for k, v in issues.items() if v)
        print(f"  {a.get('name')} ({a.get('actionType')}): {a.get('completionStatus') or a.get('executionProgress')}"
              + (f"; {counts}" if counts else ""))


def main():
    workflow, branch, sha = os.environ["WORKFLOW_ID"], os.environ["BRANCH"], os.environ["SHA"]
    run = start(workflow, branch_reference(workflow, branch))
    run_id = run["id"]
    print(f"Started Xcode Cloud build {run['attributes'].get('number')} on {branch} (run {run_id})", flush=True)
    deadline = time.time() + WAIT_MINUTES * 60
    last = None
    while True:
        attributes = call("GET", f"/v1/ciBuildRuns/{run_id}")["data"]["attributes"]
        progress = attributes.get("executionProgress")
        if progress != last:
            print(f"{time.strftime('%H:%M:%S')} {progress}", flush=True)
            last = progress
        if progress == "COMPLETE":
            break
        if time.time() > deadline:
            sys.exit(f"Xcode Cloud build {attributes.get('number')} did not finish in {WAIT_MINUTES} minutes")
        time.sleep(60)
    number = attributes.get("number")
    status = attributes.get("completionStatus")
    built = (attributes.get("sourceCommit") or {}).get("commitSha", "")
    print(f"Xcode Cloud build {number}: {status}, commit {built[:7] or 'unknown'}")
    report_actions(run_id)
    if built and built != sha:
        sys.exit(f"Xcode Cloud built {built[:7]}, not {sha[:7]}: the branch moved. Push again once it settles.")
    if status != "SUCCEEDED":
        sys.exit(f"Xcode Cloud build {number} {str(status).lower()}; its log is in App Store Connect > Xcode Cloud.")
    with open(os.environ["GITHUB_OUTPUT"], "a") as f:
        f.write(f"build={number}\n")


if __name__ == "__main__":
    main()
