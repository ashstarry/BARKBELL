# SPDX-License-Identifier: AGPL-3.0-only
"""Drive both installed apps via launch arguments. Never pass a simulated trace as a device run.

Usage: paired_cases.py <phone udid> <watch udid> <out dir> [case ...]

The watch app is always the real one. The phone app is whatever answers on the normal bundle id (BARKBELL_BUNDLE_ID): the probe
(WatchProbe, ios/tools/watch/run_scenarios.sh) or the real app in its lab build (ios/tools/watchwire/). The cases
are NOT independent of the phone: every one of them expects the phone to seed the same workout when it is launched
with `--live-scenario <tag> --case <name>`. A phone app that wants to answer these cases needs a seeder that
provides exactly this (the probe's is ProbeHost.prepareLiveScenario, the real app's is WatchWireLab):
  - the running workout is named <tag> (the watch and this script recognise the run by it), coach Roxie;
  - three moves of four working rows, 60 kg x 8, row ids from 0, loads that contain 62.5; rest 3 s (10 s for
    rest-adjusted-on-both, 90 s for the undo cases);
  - per case: not running for start-from-phone / start-from-watch / widget-plan-changed (the phone starts the
    first of these itself); one move with one row for last-set-no-rest / finish-all-logged; a 40 s body-weight
    hold for timed-bodyweight; a start 900 s in the past for offline-log-replay;
  - `--resume-fixture` relaunches the phone on the same workout, `--second-workout` asks for a successor,
    `--audit <session>` and the file <tag>.health-owner in Documents belong to health-record-one.
PROBE_ONLY below lists the cases only the probe can answer, and why.
"""
import json
from pathlib import Path
import subprocess
import sys
import os
import time
import uuid

# Cases that cannot pass against the real phone app: they need something only the probe's fake port does.
PROBE_ONLY = {
    "undo-unavailable": "needs a phone that cannot undo; the real one always can",
    "interval-offline": "needs an exported interval schedule; the phone has no whole-schedule exporter yet",
    "both-log-same-set": "needs a second device's command injected inside the phone's message handling",
    "edit-on-phone-shows-on-watch": "needs a phone-side edit injected on a heartbeat",
    "finish-on-phone": "needs a phone-side finish injected on a heartbeat",
    "widget-plan-changed": "needs a plan change injected on a heartbeat",
    "stale-preview-refresh": "needs an edit injected between preview and confirm",
    "record-and-card": "needs record and card moments injected after a log",
    "rest-adjusted-on-both": "needs a second rest adjustment injected after a log",
}
phone, watch, destination, *selected = sys.argv[1:]
if os.environ.get("WATCH_REAL_PHONE") == "1":
    for name in [n for n in selected if n in PROBE_ONLY]:
        print("PROBE-ONLY", name, "-", PROBE_ONLY[name], flush=True)
    selected = [n for n in selected if n not in PROBE_ONLY] or ["log-on-watch"]
out = Path(destination)
phone_id = subprocess.check_output([sys.executable, str(Path(__file__).resolve().parents[1] / "release" / "flavor.py"),
                                    "get", "BARKBELL_BUNDLE_ID"], text=True).strip()
watch_id = phone_id + ".watchkitapp"

def sim(*args):
    return subprocess.check_output(["xcrun", "simctl", *args], text=True, timeout=60).strip()

def launch(device, app, args):
    sim("launch", "--terminate-running-process", device, app, *args)

def trial(name):
    tag = "live-" + str(uuid.uuid4())
    base = ["--live-scenario", tag, "--case", name]
    if os.environ.get("WATCH_TEST_CONTEXT_ONLY")=="1":base+=["--context-only"]
    phone_dir = Path(sim("get_app_container", phone, phone_id, "data"), "Documents")
    watch_dir = Path(sim("get_app_container", watch, watch_id, "data"), "Documents")
    if name == "health-record-one" or name.endswith("-health"):
        base += ["--exercise-health"]
    case_timeout = 150 if name == "health-record-one" else 240 if name.startswith("walk-") else 65
    def launch_case(device, app, directory, args):
        control={"arguments":args, "expires":time.time()+case_timeout+35}
        scratch=directory/"watchlab-scenario.next"
        scratch.write_text(json.dumps(control))
        scratch.replace(directory/"watchlab-scenario.json")
        launch(device, app, args)
    launch_case(phone, phone_id, phone_dir, base)
    if name.endswith("-phone-away"):
        # The phone app seeds, then goes to the background (another app in front), as in a pocket.
        time.sleep(4)
        launch(phone, "com.apple.Preferences", [])
    launch_case(watch, watch_id, watch_dir, base)
    restarted = False
    timeout = time.monotonic() + case_timeout
    result_path = watch_dir / (tag + ".verdict")
    while time.monotonic() < timeout and not result_path.exists():
        if not restarted and (watch_dir / (tag + ".restart")).exists():
            if name.startswith("phone"):
                launch_case(phone, phone_id, phone_dir, base + ["--resume-fixture"])
                (watch_dir / (tag + ".phone-restarted")).touch()
            else:
                launch_case(watch, watch_id, watch_dir, base + ["--resume-fixture"])
            restarted = True
        if not restarted and (watch_dir / (tag + ".second-workout")).exists():
            launch_case(phone, phone_id, phone_dir, base + ["--second-workout"])
            restarted = True
        time.sleep(1)
    if name == "health-record-one" and result_path.exists():
        expected_file = watch_dir / (tag+".expected-health")
        expected = expected_file.read_text().strip() if expected_file.exists() else ""
        while time.monotonic() < timeout:
            marker = phone_dir/(tag+".health-owner")
            if expected and marker.exists() and marker.read_text().split()[1:2] == [expected]:
                break
            time.sleep(1)
    for directory in (phone_dir,watch_dir):
        (directory/"watchlab-scenario.json").unlink(missing_ok=True)
    result = result_path.read_text() if result_path.exists() else "UNAVAILABLE"
    if result == "UNAVAILABLE":
        captures = [location/(tag+".jsonl") for location in (phone_dir, watch_dir)]
        if all(path.exists() and '"direction":"in"' in path.read_text() for path in captures):
            result = "TIMEOUT"
    directory = out / name
    directory.mkdir(parents=True, exist_ok=True)
    if name == "health-record-one":
        owner = phone_dir/(tag+".health-owner")
        target = watch_dir/(tag+".expected-health")
        if owner.exists() and target.exists() and owner.read_text().split()[1:2] == [target.read_text().strip()]:
            text = owner.read_text()
            (directory/"owner.txt").write_text(text)
            _, session, workout = text.strip().split()
            audit = watch_dir/("audit-"+session+".json")
            if audit.exists():
                proof = json.loads(audit.read_text())
                (directory/"health.json").write_text(json.dumps(proof, indent=2))
                if proof["workout"].lower() != workout.lower() or proof["count"] != 1 or proof["samples"] < 1:
                    result = "FAIL Health evidence"
                else:
                    # Health's own inter-device replication is asynchronous and independent of the receipt.
                    phone_audit = phone_dir/("audit-"+session+".json")
                    for _ in range(8):
                        if phone_audit.exists():
                            break
                        launch(phone, phone_id, ["--audit", session])
                        for _ in range(15):
                            if phone_audit.exists():
                                break
                            time.sleep(1)
                    if phone_audit.exists():
                        other = json.loads(phone_audit.read_text())
                        (directory/"phone-health.json").write_text(json.dumps(other, indent=2))
                        if other != proof:
                            result = "FAIL unmatched Health records"
                    else:
                        result = "UNAVAILABLE"
                        (directory/"phone-health.json").write_text(json.dumps({"externalID":session,"observed":False}))
            else:
                result = "UNAVAILABLE"
        else:
            result = "UNAVAILABLE"
    trail = watch_dir / (tag + ".trail")
    if trail.exists():
        (directory / "trail.txt").write_bytes(trail.read_bytes())
    for side, location in [("phone",phone_dir),("watch",watch_dir)]:
        path = location / (tag+".jsonl")
        content = path.read_bytes() if path.exists() else b""
        (directory / (side+".device.jsonl")).write_bytes(content)
        if result == "PASS":
            (directory / (side+".jsonl")).write_bytes(content)
        elif (directory / (side+".simulated.jsonl")).exists():
            (directory / (side+".jsonl")).write_bytes((directory / (side+".simulated.jsonl")).read_bytes())
    if name=="stale-preview-refresh" and result=="PASS":
        records=[json.loads(line) for line in (directory/"phone.device.jsonl").read_text().splitlines()]
        previews={r["sequence"] for r in records if r.get("action")=="preview" and r["direction"]=="in"}
        # A bundled replay is logged as a batch; the normal healthy sequence here uses individual commands.
        if len(previews)!=2:result="FAIL preview refresh count"
    if name == "log-feels-instant" and result=="PASS":
        import statistics
        samples=json.loads((watch_dir/(tag+".timings")).read_text())
        events=[json.loads(line) for line in (directory/"phone.device.jsonl").read_text().splitlines()]
        phone_times=[]
        for count,(tap,local,received) in enumerate(samples,1):
            snapshots=[e["time"] for e in events if e["direction"]=="out" and e["kind"]=="snapshot" and e.get("name")==tag and e.get("logged")==count and e["time"]>=tap]
            if not snapshots:raise ValueError("Missing authoritative phone snapshot")
            phone_times.append(1000*(min(snapshots)-tap))
        median=statistics.median(r[2] for r in samples)
        slowest=max(r[1] for r in samples)
        stats={"tap_local_received":samples,"phone_ms":phone_times,"median_received_ms":median}
        (directory/"timings.json").write_text(json.dumps(stats,indent=2))
        print(f"MEASURE local max={slowest:.2f} ms; authoritative phone median={statistics.median(phone_times):.2f} ms; received median={median:.2f} ms",flush=True)
        if len(samples)!=5 or slowest>100 or statistics.median(phone_times)>median:result="FAIL latency"
    (directory/"device-result.txt").write_text(result+"\n")
    print(result, name, "(paired)", flush=True)
    return result

names = selected or sorted(path.name for path in out.iterdir() if path.is_dir() and (path/"watch.jsonl").exists() and (path/"phone.simulated.jsonl").exists() and not path.name.startswith("device-"))
if not selected:
    names += ["stale-preview-refresh","log-feels-instant","offline-rest","add-set-on-wrist", "offline-log-replay", "interval-offline"]
failed = False
for name in names:
    try:
        result = trial(name)
        if result in {"UNAVAILABLE","TIMEOUT"}:
            print("RETRY", name, flush=True)
            result = trial(name)
    except (subprocess.SubprocessError,OSError) as error:
        print("FAIL", name, error, flush=True)
        result = "FAIL"
    failed |= result != "PASS"
if failed:
    sys.exit(1)
