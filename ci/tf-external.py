#!/usr/bin/env python3
# Submit an EXISTING build to external TestFlight beta review via ASC API.
# No compile/upload. Triggered by ci/release-mode.txt = tf-external.
# The ASC web UI fails this with a generic error; the API returns the
# exact reason, which we print (phone digits masked: public repo logs).
import base64, json, os, re, subprocess, sys, time
import urllib.request, urllib.error, urllib.parse

API = "https://api.appstoreconnect.apple.com/v1"
BUNDLE_ID = "com.liujie.muse.player"
BUILD_NUMBER = os.environ.get("TF_EXTERNAL_BUILD", "1761")
PLATFORM = os.environ.get("TF_EXTERNAL_PLATFORM", "TV_OS")
GROUP_NAME = os.environ.get("TF_EXTERNAL_GROUP", "刘杰")
kid, iss = os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"]

key = os.environ["ASC_PRIVATE_KEY"].replace("\\n", "\n")
key_path = f"/tmp/AuthKey_{kid}.p8"
with open(key_path, "w") as f:
    f.write(key if key.endswith("\n") else key + "\n")
os.chmod(key_path, 0o600)


def b64(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


_jwt = [None, 0]


def jwt():
    if _jwt[0] and time.time() - _jwt[1] < 600:
        return _jwt[0]
    now = int(time.time())
    head = b64(json.dumps({"alg": "ES256", "kid": kid, "typ": "JWT"}).encode())
    body = b64(json.dumps({"iss": iss, "iat": now, "exp": now + 900,
                           "aud": "appstoreconnect-v1"}).encode())
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path],
                         input=f"{head}.{body}".encode(),
                         capture_output=True, check=True).stdout

    def read_int(d, i):
        ln = d[i + 1]
        return d[i + 2:i + 2 + ln].lstrip(b"\x00").rjust(32, b"\x00"), i + 2 + ln

    r, i = read_int(der, 2)
    s, i = read_int(der, i)
    _jwt[0], _jwt[1] = f"{head}.{body}.{b64(r + s)}", now
    return _jwt[0]


class ASCError(Exception):
    def __init__(self, code, detail):
        super().__init__(f"HTTP {code}: {detail}")
        self.code = code
        self.detail = detail


def mask(text):
    return re.sub(r"\d{7,}", lambda m: m.group(0)[:3] + "***", str(text))


def api(method, path, payload=None):
    req = urllib.request.Request(
        API + path, method=method,
        data=json.dumps(payload).encode() if payload is not None else None,
        headers={"Authorization": f"Bearer {jwt()}",
                 "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read()
            return resp.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raise ASCError(e.code, e.read().decode(errors="replace")[:1200])


def get_all(path):
    out, included, url = [], [], path
    while url:
        _, data = api("GET", url)
        out += data.get("data", []) if isinstance(data.get("data"), list) else []
        included += data.get("included", [])
        nxt = (data.get("links") or {}).get("next")
        url = nxt[len(API):] if nxt and nxt.startswith(API) else None
    return out, included


def normalize_phone(raw):
    s = re.sub(r"[\s\-()]", "", (raw or "").strip())
    if s.startswith("+82"):
        rest = s[3:].lstrip("0")
    elif s.startswith("82") and len(s) >= 12:
        rest = s[2:].lstrip("0")
    elif s.startswith("0"):
        rest = s[1:]
    else:
        return raw
    if len(rest) == 10 and rest.startswith("10"):
        return f"+82 10 {rest[2:6]} {rest[6:]}"
    return "+82 " + rest


def main():
    apps, _ = get_all("/apps?filter[bundleId]=" + urllib.parse.quote(BUNDLE_ID))
    if not apps:
        print(f"::error::app {BUNDLE_ID} not found")
        return 1
    app_id = apps[0]["id"]
    print(f"::notice::TF-EXTERNAL app={app_id} build={BUILD_NUMBER} platform={PLATFORM}")

    builds, included = get_all(
        f"/builds?filter[app]={app_id}&filter[version]={BUILD_NUMBER}"
        "&include=preReleaseVersion,buildBetaDetail&limit=50")
    versions = {x["id"]: x["attributes"] for x in included
                if x["type"] == "preReleaseVersions"}
    beta = {x["id"]: x["attributes"] for x in included
            if x["type"] == "buildBetaDetails"}
    target = None
    for b in builds:
        rel = b.get("relationships") or {}
        vid = ((rel.get("preReleaseVersion") or {}).get("data") or {}).get("id")
        plat = (versions.get(vid) or {}).get("platform")
        print(f"build {BUILD_NUMBER} platform={plat} state="
              f"{b['attributes'].get('processingState')} expired="
              f"{b['attributes'].get('expired')}")
        if plat == PLATFORM:
            target = b
    if target is None:
        print(f"::error::no {PLATFORM} build {BUILD_NUMBER} in ASC")
        return 1
    bid = target["id"]
    rel = target.get("relationships") or {}
    beta_id = ((rel.get("buildBetaDetail") or {}).get("data") or {}).get("id")
    print(f"beta detail: {beta.get(beta_id)}")

    # Beta app localizations: description / feedback email / privacy URL.
    locs, _ = get_all(f"/apps/{app_id}/betaAppLocalizations?limit=200")
    print(f"betaAppLocalizations: {len(locs)}")
    for loc in locs:
        la = loc["attributes"]
        print(f" locale={la.get('locale')} descLen={len(la.get('description') or '')} "
              f"feedback={'set' if la.get('feedbackEmail') else 'MISSING'} "
              f"privacy={'set' if la.get('privacyPolicyUrl') else 'MISSING'} "
              f"marketing={'set' if la.get('marketingUrl') else 'empty'}")
        patch = {}
        if not (la.get("description") or "").strip():
            patch["description"] = "个人媒体播放器测试。用户自行导入订阅源，应用不提供媒体内容。"
        if not (la.get("feedbackEmail") or "").strip():
            patch["feedbackEmail"] = "liu12jie345@icloud.com"
        if not (la.get("privacyPolicyUrl") or "").strip():
            patch["privacyPolicyUrl"] = (
                "https://raw.githubusercontent.com/mhbv8mh22m-ui/"
                "muse-one/main/docs/privacy.html")
        if patch:
            api("PATCH", f"/betaAppLocalizations/{loc['id']}",
                {"data": {"type": "betaAppLocalizations", "id": loc["id"],
                          "attributes": patch}})
            print(f"  filled {sorted(patch)}")

    # Review detail: contact / demo account / notes. Phone normalized.
    _, detail_resp = api("GET", f"/apps/{app_id}/betaAppReviewDetail")
    detail = detail_resp.get("data") or {}
    da = detail.get("attributes") or {}
    phone = da.get("contactPhone") or ""
    print(f"reviewDetail first={'set' if da.get('contactFirstName') else 'MISSING'} "
          f"last={'set' if da.get('contactLastName') else 'MISSING'} "
          f"email={'set' if da.get('contactEmail') else 'MISSING'} "
          f"phonePrefix={phone[:4]!r} phoneLen={len(phone)} "
          f"demoRequired={da.get('demoAccountRequired')} "
          f"notesLen={len(da.get('notes') or '')}")
    if not phone.strip():
        print("::error::contactPhone is EMPTY in ASC Test Information; "
              "fill it once in the web UI, then rerun")
        return 1
    patch = {"demoAccountRequired": False}
    fixed = normalize_phone(phone)
    if fixed != phone:
        patch["contactPhone"] = fixed
        print(f"phone normalized to prefix {fixed[:7]!r} len {len(fixed)}")
    if not (da.get("contactFirstName") or "").strip():
        patch["contactFirstName"] = "杰"
    if not (da.get("contactLastName") or "").strip():
        patch["contactLastName"] = "刘"
    if not (da.get("contactEmail") or "").strip():
        patch["contactEmail"] = "liu12jie345@icloud.com"
    if not (da.get("notes") or "").strip():
        patch["notes"] = "无需登录。个人媒体播放器，用户自行导入订阅源；应用不提供媒体内容。"
    api("PATCH", f"/betaAppReviewDetails/{detail['id']}",
        {"data": {"type": "betaAppReviewDetails", "id": detail["id"],
                  "attributes": patch}})
    print(f"reviewDetail patched {sorted(patch)}")

    # External group + public link.
    groups, _ = get_all(f"/betaGroups?filter[app]={app_id}&limit=200")
    external = [g for g in groups if not g["attributes"].get("isInternalGroup")]
    ext = next((g for g in external
                if g["attributes"].get("name") == GROUP_NAME), None) \
        or (external[0] if external else None)
    if ext is None:
        print("::error::no external beta group found")
        return 1
    ext_id = ext["id"]
    limit = max(int(ext["attributes"].get("publicLinkLimit") or 0), 100)
    api("PATCH", f"/betaGroups/{ext_id}",
        {"data": {"type": "betaGroups", "id": ext_id,
                  "attributes": {"publicLinkEnabled": True,
                                 "publicLinkLimitEnabled": True,
                                 "publicLinkLimit": limit}}})
    _, ext_now = api("GET", f"/betaGroups/{ext_id}")
    ea = (ext_now.get("data") or {}).get("attributes") or {}
    print(f"external group '{ea.get('name')}' publicLinkEnabled="
          f"{ea.get('publicLinkEnabled')} limit={ea.get('publicLinkLimit')} "
          f"link={'set (copy from ASC)' if ea.get('publicLink') else 'NOT SET'}")

    existing, _ = get_all(f"/betaGroups/{ext_id}/relationships/builds?limit=200")
    if bid not in {x["id"] for x in existing}:
        api("POST", f"/betaGroups/{ext_id}/relationships/builds",
            {"data": [{"type": "builds", "id": bid}]})
        print(f"build {BUILD_NUMBER} added to external group")
    else:
        print(f"build {BUILD_NUMBER} already in external group")

    bloc, _ = get_all(f"/builds/{bid}/betaBuildLocalizations?limit=200")
    zh = next((x for x in bloc if x["attributes"].get("locale") == "zh-Hans"), None)
    whats_new = "测试播放功能齐全度流畅度"
    if zh is None:
        api("POST", "/betaBuildLocalizations",
            {"data": {"type": "betaBuildLocalizations",
                      "attributes": {"locale": "zh-Hans", "whatsNew": whats_new},
                      "relationships": {"build": {"data": {"type": "builds",
                                                           "id": bid}}}}})
        print("whatsNew created zh-Hans")
    elif not (zh["attributes"].get("whatsNew") or "").strip():
        api("PATCH", f"/betaBuildLocalizations/{zh['id']}",
            {"data": {"type": "betaBuildLocalizations", "id": zh["id"],
                      "attributes": {"whatsNew": whats_new}}})
        print("whatsNew filled zh-Hans")

    submission = None
    try:
        _, sub_resp = api("GET", f"/builds/{bid}/betaAppReviewSubmission")
        submission = sub_resp.get("data")
    except ASCError as e:
        if e.code != 404:
            raise
    if submission:
        state = (submission.get("attributes") or {}).get("betaReviewState")
        print(f"::notice::TF-EXTERNAL build {BUILD_NUMBER} already submitted: {state}")
        return 0
    try:
        _, created = api("POST", "/betaAppReviewSubmissions",
                         {"data": {"type": "betaAppReviewSubmissions",
                                   "relationships": {"build": {"data": {
                                       "type": "builds", "id": bid}}}}})
    except ASCError as e:
        print(f"::error::TF-EXTERNAL submit failed HTTP {e.code}: {mask(e.detail)}")
        return 1
    state = ((created.get("data") or {}).get("attributes") or {}).get("betaReviewState")
    print(f"::notice::TF-EXTERNAL build {BUILD_NUMBER} submitted for Beta "
          f"App Review: {state}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except ASCError as e:
        print(f"::error::TF-EXTERNAL ASC HTTP {e.code}: {mask(e.detail)}")
        sys.exit(1)
