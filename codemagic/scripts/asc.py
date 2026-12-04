#!/usr/bin/env python3
"""App Store Connect API helper for the upload workflow. Standard library + openssl only.

    asc.py check                 test the API key; report the app record, bundle ID, certificates
    asc.py prepare <folder>      make a temporary Apple Distribution certificate and an App Store
                                 profile for the app (files go in <folder>)
    asc.py cleanup <folder>      revoke that certificate and delete that profile
    asc.py store [build]         prepare the App Store version from .github/appstore (no review)
    asc.py submit [build]        send that prepared version to App Review
    asc.py team-id               print the Team ID (the app's bundle ID seed ID)
    asc.py next-build [floor]    print the next free build number (above every uploaded build and floor)

Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (the .p8 file), BUNDLE_ID (optional),
ASC_TOKEN_STYLE ("team" or "individual", set by `check`). Nothing secret is ever printed.
"""
import base64
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

API = "https://api.appstoreconnect.apple.com"
BUNDLE_ID = os.environ.get("BUNDLE_ID", "com.tabdnger.dawbreaker")
APP_NAME = os.environ.get("APP_NAME", "DAWBREAKER")
# Set PLUGIN_BUNDLE_ID only for an app that embeds an AUv3 extension; DAWBREAKER has none.
PLUGIN_BUNDLE_ID = os.environ.get("PLUGIN_BUNDLE_ID", "")


def say(level, title, message):
    message = str(message).replace("%", "%25").replace("\r", "").replace("\n", "%0A")
    print(f"::{level} title={title}::{message}", flush=True)


def b64url(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def der_signature_to_raw(der):
    """openssl gives ECDSA signatures as DER; a JWT wants r and s as 32 bytes each."""
    index = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    out = b""
    for _ in range(2):
        if der[index] != 0x02:
            raise ValueError("unexpected signature format")
        length = der[index + 1]
        value = der[index + 2:index + 2 + length].lstrip(b"\x00")
        out += value.rjust(32, b"\x00")
        index += 2 + length
    return out


def token(style):
    header = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"].strip(), "typ": "JWT"}
    now = int(time.time())
    payload = {"iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"}
    if style == "team":
        payload["iss"] = os.environ.get("ASC_ISSUER_ID", "").strip()
    else:
        payload["sub"] = "user"          # an Individual API key
    signing_input = (b64url(json.dumps(header, separators=(",", ":")).encode()) + "." +
                     b64url(json.dumps(payload, separators=(",", ":")).encode())).encode()
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", os.environ["ASC_KEY_PATH"]],
                         input=signing_input, capture_output=True, check=True).stdout
    return signing_input.decode() + "." + b64url(der_signature_to_raw(der))


# App Store Connect sometimes answers slowly or drops the connection (a build once failed on a
# 60 s read timeout). Every call retries network errors, 429 and 5xx with growing waits.
CALL_ATTEMPTS = 5
CALL_TIMEOUT = 120
RETRY_STATUS = {429, 500, 502, 503, 504}


def call(method, path, body=None, style=None):
    style = style or os.environ.get("ASC_TOKEN_STYLE", "team")
    data = json.dumps(body).encode() if body is not None else None
    last_problem = ""
    for attempt in range(1, CALL_ATTEMPTS + 1):
        request = urllib.request.Request(API + path, data=data, method=method)
        request.add_header("Authorization", "Bearer " + token(style))
        if data is not None:
            request.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(request, timeout=CALL_TIMEOUT) as response:
                raw = response.read()
                return response.status, (json.loads(raw) if raw else {})
        except urllib.error.HTTPError as error:
            raw = error.read()
            try:
                js = json.loads(raw)
            except Exception:
                js = {"raw": raw.decode(errors="replace")[:400]}
            if error.code not in RETRY_STATUS or attempt == CALL_ATTEMPTS:
                return error.code, js
            last_problem = f"HTTP {error.code}"
        except (urllib.error.URLError, TimeoutError, ConnectionError, OSError) as error:
            last_problem = f"{type(error).__name__}: {error}"
            if attempt == CALL_ATTEMPTS:
                # Reported like an HTTP failure (status 0) so callers print a clear message
                # instead of a traceback.
                return 0, {"raw": f"no answer from App Store Connect after {CALL_ATTEMPTS} tries ({last_problem})"}
        wait = min(5 * 2 ** (attempt - 1), 60)
        print(f"App Store Connect {method} {path.split('?')[0]}: {last_problem}; retrying in {wait} s "
              f"({attempt}/{CALL_ATTEMPTS - 1})", file=sys.stderr)
        time.sleep(wait)
    return 0, {"raw": "no answer from App Store Connect"}


def problem(js):
    errors = js.get("errors") or []
    if errors:
        e = errors[0]
        return f"{e.get('title', '')}: {e.get('detail', '')}".strip(": ")
    return js.get("raw", "")


def check():
    status_by_style = {}
    style, apps = None, None
    for candidate in ("team", "individual"):
        status, js = call("GET", "/v1/apps?limit=200", style=candidate)
        status_by_style[candidate] = (status, problem(js))
        if status == 200:
            style, apps = candidate, js.get("data", [])
            break
    if style is None:
        team = status_by_style.get("team")
        say("error", "API key", f"App Store Connect refused the API key (team key: HTTP {team[0]} {team[1]}; "
            f"individual key: HTTP {status_by_style.get('individual', ('-', ''))[0]}). Check ASC_KEY_ID, ASC_ISSUER_ID "
            "and that ASC_KEY_P8 is the .p8 of that same key, and that the key is still active.")
        sys.exit(1)
    github_env = os.environ.get("GITHUB_ENV")
    if github_env:
        with open(github_env, "a") as f:
            f.write(f"ASC_TOKEN_STYLE={style}\n")
    say("notice", "API key", f"The API key works ({style} key).")
    blocking = []

    app = next((a for a in apps if a.get("attributes", {}).get("bundleId") == BUNDLE_ID), None)
    if app and github_env:
        with open(github_env, "a") as f:
            f.write(f"ASC_APP_ID={app['id']}\n")
    if app:
        a = app["attributes"]
        say("notice", "App record", f"Found the app in App Store Connect: {a.get('name')} ({BUNDLE_ID}), Apple ID {app['id']}.")
    else:
        names = ", ".join(f"{a['attributes'].get('name')} ({a['attributes'].get('bundleId')})" for a in apps) or "none"
        say("error", "App record", f"No app in App Store Connect uses {BUNDLE_ID} (apps this key sees: {names}). "
            f"Create it first: App Store Connect › Apps › + › New App, bundle ID {BUNDLE_ID}.")
        if os.environ.get("ALLOW_MISSING_APP") != "1":
            blocking.append("app record")

    status, js = call("GET", f"/v1/bundleIds?filter[identifier]={BUNDLE_ID}&limit=50")
    if status == 200:
        found = any(d["attributes"].get("identifier") == BUNDLE_ID for d in js.get("data", []))
        say("notice", "Bundle ID", f"{BUNDLE_ID} is {'registered' if found else 'not registered yet (the upload will register it)'}.")
    else:
        say("warning", "Bundle ID", f"Can't read identifiers (HTTP {status} {problem(js)}). Signing needs an Admin API key.")

    status, js = call("GET", "/v1/certificates?limit=200")
    if status == 200:
        kinds = {}
        for c in js.get("data", []):
            kind = c["attributes"].get("certificateType")
            kinds[kind] = kinds.get(kind, 0) + 1
        say("notice", "Certificates", "Signing access OK. Certificates on the account: " +
            (", ".join(f"{k} x{v}" for k, v in kinds.items()) or "none"))
    else:
        say("error", "Certificates", f"This API key can't manage certificates (HTTP {status} {problem(js)}). "
            "Make a key with the Admin role: App Store Connect › Users and Access › Integrations › Team Keys.")
        blocking.append("signing access")
    if blocking:
        sys.exit(1)


def builds():
    """The latest builds of the app and where Apple is with each (processing, valid, invalid)."""
    app_id = os.environ.get("ASC_APP_ID")
    if not app_id:
        say("error", "Builds", "No app record found, so there are no builds to show.")
        sys.exit(1)
    status, js = call("GET", f"/v1/builds?filter[app]={app_id}&sort=-uploadedDate&limit=5&include=preReleaseVersion")
    if status != 200:
        say("error", "Builds", f"Couldn't read builds: HTTP {status} {problem(js)}")
        sys.exit(1)
    versions = {v["id"]: v["attributes"].get("version") for v in js.get("included", []) if v.get("type") == "preReleaseVersions"}
    rows = []
    for b in js.get("data", []):
        a = b["attributes"]
        pre = (b.get("relationships", {}).get("preReleaseVersion", {}) or {}).get("data") or {}
        rows.append(f"{versions.get(pre.get('id'), '?')} ({a.get('version')}): {a.get('processingState')}, "
                    f"uploaded {str(a.get('uploadedDate', '')).replace('T', ' ')}"
                    + (", expired" if a.get("expired") else ""))
    say("notice", "Builds", " | ".join(rows) if rows else "No builds yet (a fresh upload can take a few minutes to appear).")


def testflight():
    """Why a build does or doesn't show in the TestFlight app: its beta state, the tester groups,
    which groups have it, and how many testers each group has (counts only, no names)."""
    app_id = os.environ.get("ASC_APP_ID")
    if not app_id:
        say("error", "TestFlight", "No app record found.")
        sys.exit(1)
    status, js = call("GET", f"/v1/builds?filter[app]={app_id}&sort=-uploadedDate&limit=3")
    for b in js.get("data", []) if status == 200 else []:
        a = b["attributes"]
        s2, d = call("GET", f"/v1/builds/{b['id']}/buildBetaDetail")
        detail = d.get("data", {}).get("attributes", {}) if s2 == 200 else {}
        say("notice", "Build " + str(a.get("version")),
            f"processing {a.get('processingState')} · internal testing: {detail.get('internalBuildState', '?')} · "
            f"external testing: {detail.get('externalBuildState', '?')} · encryption declared: {a.get('usesNonExemptEncryption')} · "
            f"minimum iPadOS {a.get('minOsVersion')} · expired {a.get('expired')}")
    status, js = call("GET", f"/v1/apps/{app_id}/betaGroups?limit=50")
    if status != 200:
        say("error", "Tester groups", f"Couldn't read tester groups: HTTP {status} {problem(js)}")
        return
    groups = js.get("data", [])
    if not groups:
        say("warning", "Tester groups", "There are no TestFlight tester groups for this app yet.")
    for g in groups:
        a = g["attributes"]
        s3, t = call("GET", f"/v1/betaGroups/{g['id']}/betaTesters?limit=200")
        testers = len(t.get("data", [])) if s3 == 200 else "?"
        s4, bl = call("GET", f"/v1/betaGroups/{g['id']}/builds?limit=50")
        builds = ", ".join(x["attributes"].get("version", "?") for x in bl.get("data", [])) if s4 == 200 else "?"
        say("notice", "Tester group",
            f"\"{a.get('name')}\" · {'internal' if a.get('isInternalGroup') else 'external'} · "
            f"gets every build automatically: {a.get('hasAccessToAllBuilds')} · testers: {testers} · builds in it: {builds or 'none'}"
            + (f" · public link: {a.get('publicLink')}" if a.get("publicLinkEnabled") else ""))
        for tester in (t.get("data", []) if s3 == 200 else []):
            ta = tester["attributes"]
            say("notice", "Tester", f"in \"{a.get('name')}\": invitation {ta.get('state')} (sent by {ta.get('inviteType')})")


def wait(build_number, minutes=35):
    """Waits until Apple has processed the uploaded build, then adds it to the internal tester
    groups that don't receive every build automatically (otherwise TestFlight shows no builds)."""
    app_id = os.environ.get("ASC_APP_ID")
    deadline = time.time() + minutes * 60
    build, state = None, None
    while time.time() < deadline:
        status, js = call("GET", f"/v1/builds?filter[app]={app_id}&filter[version]={build_number}&limit=5")
        data = js.get("data", []) if status == 200 else []
        if data:
            build = data[0]
            state = build["attributes"].get("processingState")
            print(f"build {build_number}: {state}", flush=True)
            if state in ("VALID", "INVALID", "FAILED"):
                break
        else:
            print(f"build {build_number}: not visible yet", flush=True)
        time.sleep(30)
    if build is None or state == "PROCESSING":
        say("warning", "Processing", f"Apple is still processing build {build_number}. Check again later with mode \"status\".")
        return
    if state != "VALID":
        say("error", "Processing", f"Apple marked build {build_number} {state}. The reason is in the email App Store Connect "
            "sends to the account holder (look for ITMS codes).")
        sys.exit(1)
    say("notice", "Processing", f"Apple finished processing build {build_number}: VALID.")
    notes_file = os.environ.get("WHATS_NEW_FILE", "")
    if notes_file and os.path.isfile(notes_file):
        notes = open(notes_file, encoding="utf-8").read().strip()[:4000]
        if notes:
            ok, why = upsert(f"/v1/builds/{build['id']}/betaBuildLocalizations", "betaBuildLocalizations",
                             lambda a: str(a.get("locale", "")).startswith("en"),
                             {"whatsNew": notes}, {"build": {"data": {"type": "builds", "id": build["id"]}}})
            if ok:
                say("notice", "What to Test", f"Saved the changelog as the What to Test notes for build {build_number}.")
            else:
                say("warning", "What to Test", f"Couldn't save the What to Test notes: {why}")
    status, js = call("GET", f"/v1/apps/{app_id}/betaGroups?limit=50")
    for group in js.get("data", []) if status == 200 else []:
        a = group["attributes"]
        if a.get("isInternalGroup") and not a.get("hasAccessToAllBuilds"):
            s2, j2 = call("POST", f"/v1/betaGroups/{group['id']}/relationships/builds",
                          {"data": [{"type": "builds", "id": build["id"]}]})
            if s2 in (200, 201, 204):
                say("notice", "TestFlight", f"Added build {build_number} to the internal group \"{a.get('name')}\".")
            else:
                say("warning", "TestFlight", f"Couldn't add build {build_number} to \"{a.get('name')}\": HTTP {s2} {problem(j2)}")
    time.sleep(20)
    s3, d = call("GET", f"/v1/builds/{build['id']}/buildBetaDetail")
    if s3 == 200:
        say("notice", "TestFlight", f"Build {build_number}: internal testing {d['data']['attributes'].get('internalBuildState')}.")


def next_build(floor):
    """Choose a build above every uploaded build, treating the requested floor as a minimum."""
    if floor and not re.fullmatch(r"[0-9]+", str(floor)):
        sys.exit("DAWBREAKER_BUILD_NUMBER must be a whole number")
    app_id = os.environ.get("ASC_APP_ID")
    if not app_id:
        sys.exit("Missing ASC_APP_ID; cannot safely allocate a build number")
    highest = 0
    path = f"/v1/builds?filter[app]={app_id}&sort=-uploadedDate&limit=200&fields[builds]=version"
    seen = set()
    while path:
        if path in seen or not path.startswith("/v1/"):
            sys.exit("Invalid App Store Connect pagination")
        seen.add(path)
        status, js = call("GET", path)
        if status != 200:
            sys.exit(f"Couldn't read builds: HTTP {status} {problem(js)}")
        for b in js["data"]:
            version = str(b["attributes"].get("version", ""))
            if version.isdigit():
                highest = max(highest, int(version))
            elif version:
                highest = max(highest, int(version.split(".")[0]))
        link = js.get("links", {}).get("next")
        if link and not link.startswith(API + "/v1/"):
            sys.exit("Unexpected App Store Connect pagination URL")
        path = link[len(API):] if link else None
    print(max(highest + 1, int(floor or 0)))


def team_id():
    """The Team ID, read from the app's bundle ID (its seed ID is the team's App ID prefix).
    Printed alone on stdout."""
    # Every bundle ID on the team carries the same seed (the Team ID), so any registered one
    # will do: the app's own if it exists, else the first on the account (MS26, Red Clip...).
    status, js = call("GET", "/v1/bundleIds?fields[bundleIds]=identifier,seedId&limit=200")
    if status != 200:
        say("error", "Team ID", f"Couldn't read the bundle IDs: HTTP {status} {problem(js)}")
        sys.exit(1)
    items = [b["attributes"] for b in js.get("data", []) if b["attributes"].get("seedId")]
    own = [b["seedId"] for b in items if b.get("identifier") == BUNDLE_ID]
    seeds = own or [b["seedId"] for b in items]
    if not seeds:
        say("error", "Team ID", "No bundle IDs on this team yet; set APPLE_TEAM_ID (developer.apple.com › Membership) instead.")
        sys.exit(1)
    print(seeds[0])


def find_build(app_id, build_number):
    if build_number:
        status, js = call("GET", f"/v1/builds?filter[app]={app_id}&filter[version]={build_number}&limit=5")
    else:
        status, js = call("GET", f"/v1/builds?filter[app]={app_id}&filter[processingState]=VALID&sort=-uploadedDate&limit=1")
    data = js.get("data", []) if status == 200 else []
    return data[0] if data else None


def upsert(list_path, item_type, match, attributes, create_relationships):
    """Updates the first item at list_path that `match` accepts, or creates one."""
    status, js = call("GET", list_path)
    existing = next((d for d in js.get("data", []) if match(d["attributes"])), None) if status == 200 else None
    if existing:
        s2, j2 = call("PATCH", f"/v1/{item_type}/{existing['id']}",
                      {"data": {"type": item_type, "id": existing["id"], "attributes": attributes}})
        return s2 == 200, f"HTTP {s2} {problem(j2)}"
    s2, j2 = call("POST", f"/v1/{item_type}", {"data": {"type": item_type, "attributes": attributes,
                                                         "relationships": create_relationships}})
    return s2 == 201, f"HTTP {s2} {problem(j2)}"


def external(build_number):
    """Fills in TestFlight's test information, adds the build to the external group and sends it
    to Beta App Review, so the group's public link can be shared once Apple approves it."""
    app_id = os.environ["ASC_APP_ID"]
    here = os.path.dirname(os.path.abspath(__file__))
    description = open(os.path.join(here, "..", "testflight", "beta-description.txt")).read().strip()
    hand_written = os.path.join(here, "..", "testflight", "what-to-test.txt")
    notes_file = hand_written if os.path.isfile(hand_written) else os.environ.get("WHATS_NEW_FILE", "")
    what_to_test = open(notes_file, encoding="utf-8").read().strip()[:4000] if notes_file and os.path.isfile(notes_file) else ""
    feedback = os.environ.get("FEEDBACK_EMAIL", "").strip()
    contact = {
        "contactFirstName": os.environ.get("CONTACT_FIRST", "").strip(),
        "contactLastName": os.environ.get("CONTACT_LAST", "").strip(),
        "contactPhone": os.environ.get("CONTACT_PHONE", "").strip(),
        "contactEmail": os.environ.get("CONTACT_EMAIL", "").strip(),
    }

    # Anything left empty keeps what App Store Connect already has (saved by the first
    # submission), so later builds need no typing.
    status, js = call("GET", f"/v1/apps/{app_id}/betaAppLocalizations")
    saved_local = next((d for d in js.get("data", []) if str(d["attributes"].get("locale", "")).startswith("en")), None) if status == 200 else None
    if not feedback and saved_local:
        feedback = (saved_local["attributes"].get("feedbackEmail") or "").strip()
    status, js = call("GET", f"/v1/apps/{app_id}/betaAppReviewDetail")
    if status != 200:
        say("error", "Review contact", f"Couldn't read the review details: HTTP {status} {problem(js)}")
        sys.exit(1)
    detail_id = js["data"]["id"]
    saved = js["data"].get("attributes", {})
    for key in contact:
        if not contact[key]:
            contact[key] = (saved.get(key) or "").strip()
    if not feedback or not all(contact.values()):
        say("error", "External testing", "Feedback email and the review contact (name, phone, email) are all needed, and App Store Connect doesn't have them yet.")
        sys.exit(1)
    contact["demoAccountRequired"] = False

    ok, why = upsert(f"/v1/apps/{app_id}/betaAppLocalizations", "betaAppLocalizations",
                     lambda a: str(a.get("locale", "")).startswith("en"),
                     {"description": description, "feedbackEmail": feedback},
                     {"app": {"data": {"type": "apps", "id": app_id}}})
    if not ok:
        say("error", "Test information", f"Couldn't save the beta description and feedback email: {why}")
        sys.exit(1)
    say("notice", "Test information", "Saved the beta description and feedback email.")

    s2, j2 = call("PATCH", f"/v1/betaAppReviewDetails/{detail_id}",
                  {"data": {"type": "betaAppReviewDetails", "id": detail_id, "attributes": contact}})
    if s2 != 200:
        say("error", "Review contact", f"Couldn't save the review contact: HTTP {s2} {problem(j2)}")
        sys.exit(1)
    say("notice", "Review contact", "Beta App Review contact is set.")

    build = find_build(app_id, build_number)
    if build is None:
        say("error", "Build", f"Build {build_number or '(latest valid)'} isn't in App Store Connect.")
        sys.exit(1)
    number = build["attributes"].get("version")
    if build["attributes"].get("processingState") != "VALID":
        say("error", "Build", f"Build {number} is {build['attributes'].get('processingState')}, not VALID.")
        sys.exit(1)

    ok, why = upsert(f"/v1/builds/{build['id']}/betaBuildLocalizations", "betaBuildLocalizations",
                     lambda a: str(a.get("locale", "")).startswith("en"),
                     {"whatsNew": what_to_test}, {"build": {"data": {"type": "builds", "id": build["id"]}}})
    if ok:
        say("notice", "What to Test", f"Saved the What to Test notes for build {number}.")
    else:
        say("warning", "What to Test", f"Couldn't save the What to Test notes: {why}")

    status, js = call("GET", f"/v1/apps/{app_id}/betaGroups?limit=50")
    groups = [g for g in js.get("data", []) if not g["attributes"].get("isInternalGroup")] if status == 200 else []
    if not groups:
        say("error", "External group", "There is no external tester group.")
        sys.exit(1)
    for group in groups:
        s0, j0 = call("GET", f"/v1/betaGroups/{group['id']}/builds?limit=50")
        if s0 == 200:
            had = sorted((d["attributes"].get("version", "?") for d in j0.get("data", [])), key=lambda v: int(v) if str(v).isdigit() else 0)
            say("notice", "External group", f"\"{group['attributes'].get('name')}\" had builds: {', '.join(had) or 'none'}.")
        s3, j3 = call("POST", f"/v1/betaGroups/{group['id']}/relationships/builds",
                      {"data": [{"type": "builds", "id": build["id"]}]})
        name = group["attributes"].get("name")
        if s3 in (200, 201, 204):
            say("notice", "External group", f"Added build {number} to \"{name}\"."
                + (f" Public link: {group['attributes'].get('publicLink')}" if group["attributes"].get("publicLinkEnabled") else ""))
        else:
            say("warning", "External group", f"Couldn't add build {number} to \"{name}\": HTTP {s3} {problem(j3)}")

    s4, j4 = call("POST", "/v1/betaAppReviewSubmissions",
                  {"data": {"type": "betaAppReviewSubmissions",
                            "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
    if s4 == 201:
        say("notice", "Beta App Review", f"Build {number} was sent to Apple for Beta App Review.")
    else:
        say("error", "Beta App Review", f"Apple didn't accept the review submission: HTTP {s4} {problem(j4)}")
        sys.exit(1)
    time.sleep(10)
    s5, d = call("GET", f"/v1/builds/{build['id']}/buildBetaDetail")
    if s5 == 200:
        say("notice", "Beta App Review", f"Build {number}: external testing {d['data']['attributes'].get('externalBuildState')}.")


def tester(email, name, group_kind):
    """Adds one person to a TestFlight group.

    internal: the person must be a member of the App Store Connect team. If they aren't, this
    sends them a team invitation (Developer role, this app only, no certificate access) and
    stops; once they accept it, running this again adds them to the internal group.
    external: adds them to the external group straight away (TestFlight emails them)."""
    app_id = os.environ["ASC_APP_ID"]
    email = email.strip().lower()
    parts = name.strip().split()
    first = parts[0] if parts else ""
    last = " ".join(parts[1:]) if len(parts) > 1 else ""
    if "@" not in email:
        say("error", "Tester", "Give the tester's email address.")
        sys.exit(1)

    status, js = call("GET", f"/v1/apps/{app_id}/betaGroups?limit=50")
    groups = js.get("data", []) if status == 200 else []
    internal = group_kind.strip().lower() != "external"
    group = next((g for g in groups if bool(g["attributes"].get("isInternalGroup")) == internal), None)
    if group is None:
        say("error", "Tester", f"There is no {'internal' if internal else 'external'} tester group.")
        sys.exit(1)
    group_name = group["attributes"].get("name")

    if internal:
        s1, users = call("GET", "/v1/users?limit=200")
        member = next((u for u in users.get("data", []) if str(u["attributes"].get("username", "")).lower() == email), None) \
            if s1 == 200 else None
        if member is None:
            s2, invites = call("GET", "/v1/userInvitations?limit=200")
            pending = next((i for i in invites.get("data", []) if str(i["attributes"].get("email", "")).lower() == email), None) \
                if s2 == 200 else None
            if pending:
                expires = str(pending["attributes"].get("expirationDate") or "")
                still_open = expires > time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime())
                if still_open:
                    # Replacing a live invitation would expire the link already in their inbox.
                    say("notice", "Team invitation",
                        f"{email} already has an open invitation (until {expires}). They accept the email from "
                        "App Store Connect, then run this again to add them to the internal group.")
                    return
                # Expired: Apple has no "resend", so the old invitation is replaced.
                call("DELETE", f"/v1/userInvitations/{pending['id']}")
            body = {"data": {"type": "userInvitations",
                             "attributes": {"email": email, "firstName": first or "Tester", "lastName": last or APP_NAME,
                                            "roles": ["DEVELOPER"], "allAppsVisible": False, "provisioningAllowed": False},
                             "relationships": {"visibleApps": {"data": [{"type": "apps", "id": app_id}]}}}}
            s3, j3 = call("POST", "/v1/userInvitations", body)
            for _ in range(6):
                # Right after an old invitation is removed Apple can still say the email is in
                # use for a little while: wait and try again.
                if s3 != 409:
                    break
                time.sleep(20)
                s3, j3 = call("POST", "/v1/userInvitations", body)
            if s3 == 201:
                say("notice", "Team invitation",
                    f"Invited {email} to the App Store Connect team (Developer role, {APP_NAME} only, no certificate access). "
                    "Apple sends them an email: they accept it and sign in once, then run this again to add them to "
                    f"\"{group_name}\".")
            else:
                say("error", "Team invitation", f"Couldn't invite {email}: HTTP {s3} {problem(j3)}")
                sys.exit(1)
            return

    # Already a tester somewhere? Then just add them to the group.
    s4, found = call("GET", f"/v1/betaTesters?filter[email]={email}&limit=5")
    existing = (found.get("data") or [None])[0] if s4 == 200 else None
    if existing:
        s5, j5 = call("POST", f"/v1/betaGroups/{group['id']}/relationships/betaTesters",
                      {"data": [{"type": "betaTesters", "id": existing["id"]}]})
        ok = s5 in (200, 201, 204)
        why = f"HTTP {s5} {problem(j5)}"
    else:
        attributes = {"email": email}
        if first:
            attributes["firstName"] = first
        if last:
            attributes["lastName"] = last
        s5, j5 = call("POST", "/v1/betaTesters",
                      {"data": {"type": "betaTesters", "attributes": attributes,
                                "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group["id"]}]}}}})
        ok = s5 == 201
        why = f"HTTP {s5} {problem(j5)}"
    if ok:
        say("notice", "Tester", f"Added {email} to \"{group_name}\". TestFlight emails them an invitation to install {APP_NAME}.")
    else:
        say("error", "Tester", f"Couldn't add {email} to \"{group_name}\": {why}")
        sys.exit(1)


def write_state(folder, state):
    with open(os.path.join(folder, "state.json"), "w") as f:
        json.dump(state, f)




def bundle_id(identifier, name):
    """The registered App ID for `identifier`, registering it if needed."""
    status, js = call("GET", f"/v1/bundleIds?filter[identifier]={identifier}&limit=50")
    bundle = next((d for d in js.get("data", []) if d["attributes"].get("identifier") == identifier), None) if status == 200 else None
    if bundle is None:
        status, js = call("POST", "/v1/bundleIds", {"data": {"type": "bundleIds", "attributes": {
            "identifier": identifier, "name": name, "platform": "IOS"}}})
        if status != 201:
            say("error", "Bundle ID", f"Couldn't register {identifier}: HTTP {status} {problem(js)}")
            sys.exit(1)
        bundle = js["data"]
        say("notice", "Bundle ID", f"Registered {identifier}.")
    return bundle


def enable_capability(bundle, capability):
    """Turn a capability on for an App ID (already on is fine)."""
    status, js = call("POST", "/v1/bundleIdCapabilities", {"data": {"type": "bundleIdCapabilities",
        "attributes": {"capabilityType": capability},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle["id"]}}}}})
    if status == 201:
        say("notice", "Capability", f"Turned on {capability} for {bundle['attributes'].get('identifier')}.")
    elif status == 409:
        say("notice", "Capability", f"{capability} was already on.")
    else:
        say("warning", "Capability", f"Couldn't turn on {capability}: HTTP {status} {problem(js)}")


def capabilities():
    """Inter-App Audio on the app's App ID: iOS only shows AUv3 extensions to hosts that have it."""
    enable_capability(bundle_id(BUNDLE_ID, APP_NAME), "INTER_APP_AUDIO")


def prepare(folder):
    """A temporary distribution certificate and App Store profiles for the app and its AUv3
    plug-in (each needs its own), for when Xcode's cloud signing isn't available."""
    os.makedirs(folder, exist_ok=True)
    state = {}
    bundle = bundle_id(BUNDLE_ID, APP_NAME)
    enable_capability(bundle, "INTER_APP_AUDIO")     # before the profile, so the profile carries it
    plugin_bundle = bundle_id(PLUGIN_BUNDLE_ID, APP_NAME + " AUv3") if PLUGIN_BUNDLE_ID else None

    key = os.path.join(folder, "signing.key")
    csr = os.path.join(folder, "signing.csr")
    subprocess.run(["openssl", "req", "-new", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", csr,
                    "-subj", f"/CN={APP_NAME} Codemagic upload/O={APP_NAME}/C=US"], check=True, capture_output=True)
    csr_text = open(csr).read()
    certificate = None
    for kind in ("DISTRIBUTION", "IOS_DISTRIBUTION"):
        status, js = call("POST", "/v1/certificates", {"data": {"type": "certificates", "attributes": {
            "certificateType": kind, "csrContent": csr_text}}})
        if status == 201:
            certificate = js["data"]
            break
        last = f"HTTP {status} {problem(js)}"
    if certificate is None:
        say("error", "Certificate", f"Apple wouldn't create a distribution certificate: {last}. "
            "(An account can hold only a few; revoke unused ones at developer.apple.com › Certificates.)")
        sys.exit(1)
    state["certificate_id"] = certificate["id"]
    write_state(folder, state)
    with open(os.path.join(folder, "signing.cer"), "wb") as f:
        f.write(base64.b64decode(certificate["attributes"]["certificateContent"]))
    say("notice", "Certificate", f"Made a temporary {certificate['attributes'].get('certificateType')} certificate (revoked again after the upload).")

    run = os.environ.get('GITHUB_RUN_ID', int(time.time()))
    targets = [(bundle, "profile_id", "profile.mobileprovision")]
    if plugin_bundle: targets.append((plugin_bundle, "plugin_profile_id", "plugin.mobileprovision"))
    for target, key_name, file_name in targets:
        name = f"{APP_NAME} App Store upload {run}" + (" AUv3" if target is plugin_bundle else "")
        status, js = call("POST", "/v1/profiles", {"data": {"type": "profiles",
            "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": target["id"]}},
                              "certificates": {"data": [{"type": "certificates", "id": certificate["id"]}]}}}})
        if status != 201:
            say("error", "Profile", f"Apple wouldn't create the App Store profile \"{name}\": HTTP {status} {problem(js)}")
            sys.exit(1)
        profile = js["data"]
        state[key_name] = profile["id"]
        write_state(folder, state)
        with open(os.path.join(folder, file_name), "wb") as f:
            f.write(base64.b64decode(profile["attributes"]["profileContent"]))
        say("notice", "Profile", f"Made the App Store profile \"{name}\".")


def cleanup(folder):
    path = os.path.join(folder, "state.json")
    if not os.path.exists(path):
        return
    state = json.load(open(path))
    for key_name in ("profile_id", "plugin_profile_id"):
        if state.get(key_name):
            status, js = call("DELETE", f"/v1/profiles/{state[key_name]}")
            print(f"{key_name} delete: HTTP {status}")
    if state.get("certificate_id"):
        status, js = call("DELETE", f"/v1/certificates/{state['certificate_id']}")
        print(f"certificate revoke: HTTP {status}")
        if status not in (200, 204):
            say("warning", "Certificate", f"Couldn't revoke the temporary certificate (HTTP {status} {problem(js)}); "
                "revoke it at developer.apple.com › Certificates.")



# ---------------------------------------------------------------------------------------------
# App Store (not TestFlight). `store` fills in the App Store version from .github/appstore and
# attaches the build; it never sends anything to App Review. `submit` does that, and only that.

STORE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "appstore")
SCREENSHOT_TYPE = "APP_IPAD_PRO_3GEN_129"   # the 13-inch iPad set (2752 x 2064 and 2732 x 2048)
EDITABLE = ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY")


def store_text(name):
    return open(os.path.join(STORE_DIR, name)).read().strip()


def store_version(app_id, version, create):
    """The App Store version being prepared: the editable one, renamed to `version` if needed."""
    status, js = call("GET", f"/v1/apps/{app_id}/appStoreVersions?filter[platform]=IOS&limit=50")
    versions = js.get("data", []) if status == 200 else []
    editable = next((v for v in versions if v["attributes"].get("appStoreState") in EDITABLE), None)
    if editable:
        if editable["attributes"].get("versionString") != version and create:
            s2, j2 = call("PATCH", f"/v1/appStoreVersions/{editable['id']}",
                          {"data": {"type": "appStoreVersions", "id": editable["id"], "attributes": {"versionString": version}}})
            if s2 != 200:
                say("error", "App Store version", f"Couldn't rename version {editable['attributes'].get('versionString')} to {version}: HTTP {s2} {problem(j2)}")
                sys.exit(1)
            editable = j2["data"]
        return editable
    if not create:
        return None
    s3, j3 = call("POST", "/v1/appStoreVersions",
                  {"data": {"type": "appStoreVersions",
                            "attributes": {"platform": "IOS", "versionString": version},
                            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})
    if s3 != 201:
        say("error", "App Store version", f"Couldn't create version {version}: HTTP {s3} {problem(j3)}")
        sys.exit(1)
    say("notice", "App Store version", f"Created App Store version {version}.")
    return j3["data"]


def patch(item_type, item_id, attributes, title):
    status, js = call("PATCH", f"/v1/{item_type}/{item_id}",
                      {"data": {"type": item_type, "id": item_id, "attributes": attributes}})
    if status != 200:
        say("error", title, f"HTTP {status} {problem(js)}")
        return False
    return True


def upload_screenshots(localization_id, folder):
    files = sorted(f for f in os.listdir(folder) if f.lower().endswith(".png")) if os.path.isdir(folder) else []
    if not files:
        say("warning", "Screenshots", f"No screenshots in {folder}.")
        return False
    status, js = call("GET", f"/v1/appStoreVersionLocalizations/{localization_id}/appScreenshotSets")
    sets = js.get("data", []) if status == 200 else []
    shot_set = next((x for x in sets if x["attributes"].get("screenshotDisplayType") == SCREENSHOT_TYPE), None)
    if shot_set is None:
        s2, j2 = call("POST", "/v1/appScreenshotSets",
                      {"data": {"type": "appScreenshotSets", "attributes": {"screenshotDisplayType": SCREENSHOT_TYPE},
                                "relationships": {"appStoreVersionLocalization": {"data": {"type": "appStoreVersionLocalizations", "id": localization_id}}}}})
        if s2 != 201:
            say("error", "Screenshots", f"Couldn't make the 13-inch iPad screenshot set: HTTP {s2} {problem(j2)}")
            return False
        shot_set = j2["data"]
    # Replace what's there, so re-running gives exactly the files in the folder.
    s3, j3 = call("GET", f"/v1/appScreenshotSets/{shot_set['id']}/appScreenshots?limit=50")
    for old in j3.get("data", []) if s3 == 200 else []:
        call("DELETE", f"/v1/appScreenshots/{old['id']}")
    import hashlib
    for name in files:
        raw = open(os.path.join(folder, name), "rb").read()
        s4, j4 = call("POST", "/v1/appScreenshots",
                      {"data": {"type": "appScreenshots", "attributes": {"fileName": name, "fileSize": len(raw)},
                                "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": shot_set["id"]}}}}})
        if s4 != 201:
            say("error", "Screenshots", f"Couldn't reserve {name}: HTTP {s4} {problem(j4)}")
            return False
        shot = j4["data"]
        for op in shot["attributes"].get("uploadOperations") or []:
            part = raw[op["offset"]:op["offset"] + op["length"]]
            request = urllib.request.Request(op["url"], data=part, method=op.get("method", "PUT"))
            for header in op.get("requestHeaders") or []:
                request.add_header(header["name"], header["value"])
            with urllib.request.urlopen(request, timeout=120) as response:
                response.read()
        ok = patch("appScreenshots", shot["id"], {"uploaded": True, "sourceFileChecksum": hashlib.md5(raw).hexdigest()},
                   f"Screenshot {name}")
        if not ok:
            return False
        say("notice", "Screenshots", f"Uploaded {name}.")
    return True


def age_rating(app_info_id):
    """The app has none of the content the age rating asks about: every answer is None / No (4+)."""
    status, js = call("GET", f"/v1/appInfos/{app_info_id}/ageRatingDeclaration")
    if status != 200:
        say("error", "Age rating", f"Couldn't read the age rating: HTTP {status} {problem(js)}")
        return False
    declaration = js["data"]
    skip = ("kidsAgeBand", "ageRatingOverride", "ageRatingOverrideV2", "koreaAgeRatingOverride",
            "developerAgeRatingInfoUrl", "seventeenPlus")
    attributes = {}
    for key, value in declaration.get("attributes", {}).items():
        # Overrides, Korea's own rating and URLs are separate settings, not content questions.
        if key in skip or "Override" in key or "grac" in key.lower() or key.endswith("Url"):
            continue
        attributes[key] = False if isinstance(value, bool) or key in (
            "gambling", "unrestrictedWebAccess", "lootBox", "advertising", "ageAssurance", "healthOrWellnessTopics",
            "messagingAndChat", "parentalControls", "userGeneratedContent") else "NONE"
    if patch("ageRatingDeclarations", declaration["id"], attributes, "Age rating"):
        say("notice", "Age rating", "Answered None / No to every age rating question (4+).")
        return True
    return False


def store(build_number):
    """Prepares the App Store version: text, URLs, category, age rating, screenshots, review
    contact and notes, and the build. Ends with a summary of what `submit` would send."""
    app_id = os.environ["ASC_APP_ID"]
    urls = json.load(open(os.path.join(STORE_DIR, "urls.json")))
    build = find_build(app_id, build_number)
    if build is None or build["attributes"].get("processingState") != "VALID":
        say("error", "Build", f"Build {build_number or '(latest)'} isn't a VALID build in App Store Connect.")
        sys.exit(1)
    s0, pre = call("GET", f"/v1/builds/{build['id']}/preReleaseVersion")
    version = pre["data"]["attributes"]["version"] if s0 == 200 else None
    if not version:
        say("error", "Build", "Couldn't read the build's version.")
        sys.exit(1)
    number = build["attributes"].get("version")
    problems = []

    v = store_version(app_id, version, create=True)
    say("notice", "App Store version", f"Preparing {version} ({v['attributes'].get('appStoreState')}).")
    if not patch("appStoreVersions", v["id"], {"copyright": "2026 Tyrone Dangerfield", "releaseType": "MANUAL"}, "Version details"):
        problems.append("version details")

    status, js = call("GET", f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")
    local = next((d for d in js.get("data", []) if str(d["attributes"].get("locale", "")).startswith("en")), None) if status == 200 else None
    if local is None:
        say("error", "Listing", "The App Store version has no English localization.")
        sys.exit(1)
    text = {"description": store_text("description.txt"), "keywords": store_text("keywords.txt"),
            "promotionalText": store_text("promotional-text.txt")}
    if urls.get("support_url"):
        text["supportUrl"] = urls["support_url"]
    if urls.get("marketing_url"):
        text["marketingUrl"] = urls["marketing_url"]
    if patch("appStoreVersionLocalizations", local["id"], text, "Listing"):
        say("notice", "Listing", "Saved the description, keywords and promotional text.")
    else:
        problems.append("listing text")
    status, js = call("GET", f"/v1/appStoreVersionLocalizations/{local['id']}")
    if not (js.get("data", {}).get("attributes", {}).get("supportUrl") if status == 200 else None):
        problems.append("support URL (put it in .github/appstore/urls.json)")

    status, js = call("GET", f"/v1/apps/{app_id}/appInfos")
    infos = js.get("data", []) if status == 200 else []
    info = next((i for i in infos if i["attributes"].get("appStoreState", i["attributes"].get("state")) in EDITABLE + ("WAITING_FOR_REVIEW",)), infos[0] if infos else None)
    if info:
        s1, j1 = call("PATCH", f"/v1/appInfos/{info['id']}",
                      {"data": {"type": "appInfos", "id": info["id"],
                                "relationships": {"primaryCategory": {"data": {"type": "appCategories", "id": "MUSIC"}}}}})
        say("notice" if s1 == 200 else "error", "Category", "Primary category: Music." if s1 == 200 else f"HTTP {s1} {problem(j1)}")
        if s1 != 200:
            problems.append("category")
        s2, j2 = call("GET", f"/v1/appInfos/{info['id']}/appInfoLocalizations")
        info_local = next((d for d in j2.get("data", []) if str(d["attributes"].get("locale", "")).startswith("en")), None) if s2 == 200 else None
        if info_local:
            attrs = {"subtitle": store_text("subtitle.txt")}
            if urls.get("privacy_policy_url"):
                attrs["privacyPolicyUrl"] = urls["privacy_policy_url"]
            if patch("appInfoLocalizations", info_local["id"], attrs, "Subtitle and privacy policy"):
                say("notice", "Subtitle", f"Subtitle: {attrs['subtitle']}")
            s5, j5 = call("GET", f"/v1/appInfoLocalizations/{info_local['id']}")
            if not (j5.get("data", {}).get("attributes", {}).get("privacyPolicyUrl") if s5 == 200 else None):
                problems.append("privacy policy URL (put it in .github/appstore/urls.json)")
        if not age_rating(info["id"]):
            problems.append("age rating")
    else:
        problems.append("app info")

    if not patch("apps", app_id, {"contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT"}, "Content rights"):
        problems.append("content rights")

    if not upload_screenshots(local["id"], os.path.join(STORE_DIR, "screenshots")):
        problems.append("screenshots")

    s6, j6 = call("PATCH", f"/v1/appStoreVersions/{v['id']}/relationships/build",
                  {"data": {"type": "builds", "id": build["id"]}})
    if s6 in (200, 204):
        say("notice", "Build", f"Build {number} is attached to App Store version {version}.")
    else:
        say("error", "Build", f"Couldn't attach build {number}: HTTP {s6} {problem(j6)}")
        problems.append("build")

    # Review contact: the same person as TestFlight's Beta App Review contact.
    s7, j7 = call("GET", f"/v1/apps/{app_id}/betaAppReviewDetail")
    beta = j7.get("data", {}).get("attributes", {}) if s7 == 200 else {}
    review = {"contactFirstName": beta.get("contactFirstName"), "contactLastName": beta.get("contactLastName"),
              "contactPhone": beta.get("contactPhone"), "contactEmail": beta.get("contactEmail"),
              "demoAccountRequired": False, "notes": store_text("review-notes.txt")}
    s8, j8 = call("GET", f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail")
    if s8 == 200 and j8.get("data"):
        ok = patch("appStoreReviewDetails", j8["data"]["id"], review, "Review details")
    else:
        s9, j9 = call("POST", "/v1/appStoreReviewDetails",
                      {"data": {"type": "appStoreReviewDetails", "attributes": review,
                                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}})
        ok = s9 == 201
        if not ok:
            say("error", "Review details", f"HTTP {s9} {problem(j9)}")
    if ok:
        say("notice", "Review details", "App Review contact and notes are saved.")
    else:
        problems.append("review contact")

    s10, j10 = call("GET", f"/v1/apps/{app_id}/appPriceSchedule")
    if s10 != 200:
        problems.append("price (App Store Connect › Pricing and Availability)")

    say("notice", "Ready to submit?",
        f"{APP_NAME} {version} (build {number}) for iPad, category Music, rated 4+, released by hand after approval. "
        "Still to do in App Store Connect by hand: App Privacy (Data Not Collected)"
        + ("; " + "; ".join(problems) if problems else "") + ".")
    if problems:
        sys.exit(1)


def submit(build_number):
    """Sends the prepared App Store version to App Review. Run only after `store`."""
    app_id = os.environ["ASC_APP_ID"]
    v = store_version(app_id, "", create=False)
    if v is None:
        say("error", "Submit", "There's no App Store version waiting to be submitted. Run mode \"store\" first.")
        sys.exit(1)
    s0, j0 = call("GET", f"/v1/appStoreVersions/{v['id']}/build")
    attached = (j0.get("data") or {}).get("attributes", {}).get("version") if s0 == 200 else None
    if not attached or (build_number and attached != build_number):
        say("error", "Submit", f"Version {v['attributes'].get('versionString')} has build {attached or 'none'} attached, "
            f"not {build_number or 'a build'}. Run mode \"store\" for that build first.")
        sys.exit(1)
    s1, j1 = call("POST", "/v1/reviewSubmissions",
                  {"data": {"type": "reviewSubmissions", "attributes": {"platform": "IOS"},
                            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})
    if s1 != 201:
        say("error", "Submit", f"Couldn't start a review submission: HTTP {s1} {problem(j1)}")
        sys.exit(1)
    submission = j1["data"]["id"]
    s2, j2 = call("POST", "/v1/reviewSubmissionItems",
                  {"data": {"type": "reviewSubmissionItems",
                            "relationships": {"reviewSubmission": {"data": {"type": "reviewSubmissions", "id": submission}},
                                              "appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}})
    if s2 != 201:
        say("error", "Submit", f"Couldn't add version {v['attributes'].get('versionString')} to the submission: HTTP {s2} {problem(j2)}")
        sys.exit(1)
    if not patch("reviewSubmissions", submission, {"submitted": True}, "Submit"):
        sys.exit(1)
    say("notice", "Submit", f"{APP_NAME} {v['attributes'].get('versionString')} (build {attached}) was sent to App Review.")

if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else "check"
    if command == "check":
        check()
    elif command == "builds":
        builds()
    elif command == "external":
        external(sys.argv[2] if len(sys.argv) > 2 else "")
    elif command == "wait":
        wait(sys.argv[2])
    elif command == "testflight":
        builds()
        testflight()
    elif command == "tester":
        tester(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "", sys.argv[4] if len(sys.argv) > 4 else "internal")
    elif command == "prepare":
        prepare(sys.argv[2])
    elif command == "capabilities":
        capabilities()
    elif command == "cleanup":
        cleanup(sys.argv[2])
    elif command == "store":
        store(sys.argv[2] if len(sys.argv) > 2 else "")
    elif command == "team-id":
        team_id()
    elif command == "next-build":
        next_build(sys.argv[2] if len(sys.argv) > 2 else "")
    elif command == "submit":
        submit(sys.argv[2] if len(sys.argv) > 2 else "")
    else:
        sys.exit(f"unknown command {command}")
