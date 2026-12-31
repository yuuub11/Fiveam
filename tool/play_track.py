"""Google Play tracks for CI: upload to internal testing, staged rollout.

Used by .github/workflows/staging.yml and production.yml. Reads the
service account key (JSON) from the PLAY_SERVICE_ACCOUNT_JSON environment
variable and never prints it.

Commands:
  upload   --aab FILE --track internal [--status completed|draft]
  promote  --version-code N --fraction 0.1      (to production)
  rollout  --fraction 0.5                        (change the running rollout)
  halt                                           (stop the running rollout)
  resume                                         (continue a halted rollout)

A fraction of 1 (or more) completes the rollout: all users get it.
"""

from __future__ import annotations

import argparse
import json
import os
import sys

PACKAGE = os.environ.get("PLAY_PACKAGE_NAME", "app.fiveam")
SCOPE = "https://www.googleapis.com/auth/androidpublisher"


def make_service():
    """The androidpublisher v3 client. Imported here, so the unit test of
    the track logic runs without the Google libraries."""
    from google.oauth2 import service_account
    from googleapiclient.discovery import build

    raw = os.environ.get("PLAY_SERVICE_ACCOUNT_JSON", "")
    if not raw.strip():
        raise SystemExit("PLAY_SERVICE_ACCOUNT_JSON is empty.")
    creds = service_account.Credentials.from_service_account_info(
        json.loads(raw), scopes=[SCOPE])
    return build("androidpublisher", "v3", credentials=creds,
                 cache_discovery=False)


def production_release(version_code: str, fraction: float) -> dict:
    """A production release of [version_code] for a [fraction] of users."""
    if not 0 < fraction:
        raise SystemExit(f"fraction must be > 0: {fraction}")
    if fraction >= 1:
        return {"versionCodes": [version_code], "status": "completed"}
    return {"versionCodes": [version_code], "status": "inProgress",
            "userFraction": round(fraction, 4)}


def change_running(releases: list[dict], action: str,
                   fraction: float | None = None) -> list[dict]:
    """The production releases after [action] on the staged one.

    rollout: a new fraction of the inProgress release (1 completes it).
    halt: inProgress -> halted. resume: halted -> inProgress.
    The other releases (the completed one that most users still have) are
    sent back unchanged: the API replaces the whole list.
    """
    wanted = {"rollout": "inProgress", "halt": "inProgress",
              "resume": "halted"}[action]
    staged = [r for r in releases if r.get("status") == wanted]
    if len(staged) != 1:
        raise SystemExit(
            f"Expected one '{wanted}' production release, found {len(staged)}.")
    out = []
    for r in releases:
        if r is not staged[0]:
            out.append(r)
            continue
        r = dict(r)
        if action == "halt":
            r["status"] = "halted"
        elif action == "resume":
            r["status"] = "inProgress"
        else:
            if fraction is None:
                raise SystemExit("rollout needs --fraction.")
            new = production_release(r["versionCodes"][0], fraction)
            r.pop("userFraction", None)
            r.update(new)
        out.append(r)
    return out


def _commit(svc, edit_id: str) -> None:
    svc.edits().commit(packageName=PACKAGE, editId=edit_id).execute()


def cmd_upload(svc, aab: str, track: str, status: str) -> str:
    from googleapiclient.http import MediaFileUpload

    edit_id = svc.edits().insert(packageName=PACKAGE, body={}).execute()["id"]
    media = MediaFileUpload(aab, mimetype="application/octet-stream",
                            resumable=True)
    bundle = svc.edits().bundles().upload(
        packageName=PACKAGE, editId=edit_id, media_body=media).execute()
    code = str(bundle["versionCode"])
    svc.edits().tracks().update(
        packageName=PACKAGE, editId=edit_id, track=track,
        body={"track": track,
              "releases": [{"versionCodes": [code], "status": status}]},
    ).execute()
    _commit(svc, edit_id)
    return code


def cmd_promote(svc, version_code: str, fraction: float) -> None:
    edit_id = svc.edits().insert(packageName=PACKAGE, body={}).execute()["id"]
    new = production_release(version_code, fraction)
    kept = []
    if new["status"] != "completed":
        track = svc.edits().tracks().get(
            packageName=PACKAGE, editId=edit_id, track="production").execute()
        kept = [r for r in track.get("releases", [])
                if r.get("status") == "completed"]
    svc.edits().tracks().update(
        packageName=PACKAGE, editId=edit_id, track="production",
        body={"track": "production", "releases": [*kept, new]},
    ).execute()
    _commit(svc, edit_id)


def cmd_change(svc, action: str, fraction: float | None) -> list[dict]:
    edit_id = svc.edits().insert(packageName=PACKAGE, body={}).execute()["id"]
    track = svc.edits().tracks().get(
        packageName=PACKAGE, editId=edit_id, track="production").execute()
    releases = change_running(track.get("releases", []), action, fraction)
    svc.edits().tracks().update(
        packageName=PACKAGE, editId=edit_id, track="production",
        body={"track": "production", "releases": releases}).execute()
    _commit(svc, edit_id)
    return releases


def main(argv: list[str]) -> int:
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawTextHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    up = sub.add_parser("upload")
    up.add_argument("--aab", required=True)
    up.add_argument("--track", default="internal")
    up.add_argument("--status", default="completed",
                    choices=["completed", "draft"])
    pr = sub.add_parser("promote")
    pr.add_argument("--version-code", required=True)
    pr.add_argument("--fraction", type=float, required=True)
    ro = sub.add_parser("rollout")
    ro.add_argument("--fraction", type=float, required=True)
    sub.add_parser("halt")
    sub.add_parser("resume")
    a = p.parse_args(argv)

    svc = make_service()
    if a.cmd == "upload":
        code = cmd_upload(svc, a.aab, a.track, a.status)
        print(f"Uploaded version code {code} to track '{a.track}' ({a.status}).")
    elif a.cmd == "promote":
        cmd_promote(svc, a.version_code, a.fraction)
        print(f"Production: version code {a.version_code}, "
              f"{min(a.fraction, 1) * 100:g}% of users.")
    else:
        releases = cmd_change(svc, a.cmd, getattr(a, "fraction", None))
        for r in releases:
            print(f"Production release {r.get('versionCodes')}: "
                  f"{r.get('status')} {r.get('userFraction', '')}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
