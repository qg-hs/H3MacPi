"""Writes the report of an app_status.sh run: one table of what worked, how
long it took and how much memory it used, one of the memory by stage, the
failures in full, and a contact sheet of a frame of every video.

    python3 tools/perf/app_status_report.py <work dir> <report.md> [<contact sheet.jpg>]

<work dir>/notes.md, when there, is put at the top as the reading of the
numbers (written by hand; the tables are only the measurements).

The work dir may have been made on another Mac and brought here: the Mac and
the app's version are the ones in the records, and the videos are looked for
under this work dir. The contact sheet needs ffmpeg; without it the report
is written without one."""
import json, os, re, shutil, subprocess, sys

work, report = sys.argv[1:3]
sheet = sys.argv[3] if len(sys.argv) > 3 else None
repo = os.path.dirname(os.path.dirname(os.path.dirname(os.path.realpath(__file__))))
records = {}
for line in open(os.path.join(work, "results.jsonl")):
    record = json.loads(line)
    records[record["name"]] = record
records = list(records.values())


def shell(*command):
    try:
        return subprocess.run(command, capture_output=True, text=True).stdout.strip()
    except FileNotFoundError:
        return ""


def result_text(record):
    if record.get("skipped"):
        return "skipped"
    if record.get("refused"):
        return "refused"
    if record["ok"] and record.get("declined"):
        return "declined before starting"
    if record["ok"]:
        return "cancelled" if record["name"] == "cancel" else "ok"
    return "**failed**"


def here(path):
    """A video's path in this work dir, when the records came from another."""
    if os.path.exists(path) or "/home/Library/" not in path:
        return path
    return os.path.join(work, "home", "Library", path.split("/home/Library/", 1)[1])


def distinct(values):
    return " / ".join(dict.fromkeys(v for v in values if v)) or "?"


def peak(record):
    """The largest footprint of the job and the stage it was in: the engine's
    own figure for each stage, or the sampled one when that is higher."""
    stages = record.get("stage_peaks_gib") or {}
    name, value = max(stages.items(), key=lambda item: item[1]) if stages else ("-", 0.0)
    sampled = record.get("footprint_peak_gib") or 0.0
    return (sampled, "sampled") if sampled > value + 0.05 else (value, name)


def seconds(record, *names):
    return sum(t for phase, t in record.get("phases", []) if any(phase.startswith(n) for n in names))


def time_text(value):
    value = float(value or 0)
    return "%d min %02d s" % (value // 60, value % 60) if value >= 60 else "%.0f s" % value


STAGE_NAMES = {"text encoder": "text encoder", "denoise enqueue": "denoise", "denoise": "denoise",
               "video VAE load": "video VAE", "pixel head": "pixel head", "encode": "encode", "load transformer core": "DiT load",
               "refine text": "refine text", "precompute AdaLN": "precompute AdaLN", "audio VAE": "audio VAE",
               "video encoder": "video VAE encoder", "vision encoder": "image encoder", "DiT": "DiT",
               "video decoder": "video decoder", "sampled": "sampled"}


def stage_text(name):
    return STAGE_NAMES.get(name, name)


def output_text(record):
    videos = record.get("videos") or []
    if not videos:
        return "—"
    first = videos[0]
    text = "%s×%s, %s frames (%.1f s)%s" % (first.get("width"), first.get("height"), first.get("frames"),
                                       first.get("seconds") or 0, ", with audio" if first.get("audio") else ", **no audio**")
    return text + (", plus %d more" % (len(videos) - 1) if len(videos) > 1 else "")


lines = []
ok = [r for r in records if r["ok"]]
skipped = [r for r in records if r.get("skipped")]
refused = [r for r in records if r.get("refused")]
failed = [r for r in records if not r["ok"] and not r.get("skipped") and not r.get("refused")]
# Records from before the Mac and the app were written in them are this
# Mac's, and the app is this checkout as it was when the run began (not as it
# is now: a report is made again after later commits).
runs = [r["run"] for r in records if r.get("run")]
apps = distinct(run.get("app") for run in runs) if runs else "Development build, commit %s" % (
    shell("git", "-C", repo, "log", "-1", "--format=%h", "--before=" + min(r["at"] for r in records)) or "?")
macs = distinct("%s (%s), %d GB memory, macOS %s" % (
    run["machine"]["chip"], run["machine"]["model"], run["machine"]["memory_gb"], run["machine"]["macos"])
    for run in runs) if runs else "%s, %d GB memory, macOS %s" % (
    shell("sysctl", "-n", "machdep.cpu.brand_string"), int(shell("sysctl", "-n", "hw.memsize")) // 2 ** 30,
    shell("sw_vers", "-productVersion"))
models = distinct(r.get("model") for r in records)
# Records without the tool's name in them are from app_status.py, the Python
# script that app_status.sh was written from (records of the same form).
by_shell = any(run.get("tool") == "app_status.sh" for run in runs)
lines += ["# H3MacPi: video generation in the app", "",
          "These are the records taken%s by driving the app over its local API. "
          "The tables hold only the measurements; the reading of them is in “Notes”." % (
              " with `tools/perf/app_status.sh`" if by_shell else
              " with the earlier Python version, `app_status.py` (the records have the same form)"), "",
          "| Item | Value |", "|---|---|",
          "| Run | %s to %s |" % (min(r["at"] for r in records), max(r["at"] for r in records)),
          "| App | %s |" % apps,
          "| Mac | %s |" % macs]
if models != "?":
    lines += ["| Model | %s |" % models]
lines += ["| Power | %s |" % " / ".join(sorted({r.get("power", "?") for r in records})),
          "| Result | %d runs: %d ok, %d failed%s%s |" % (
              len(records), len(ok), len(failed),
              ", %d refused by the memory plan" % len(refused) if refused else "",
              ", %d skipped" % len(skipped) if skipped else ""), ""]
notes = os.path.join(work, "notes.md")
if os.path.exists(notes):
    lines += [open(notes, encoding="utf-8").read().rstrip(), ""]

lines += ["## Results by setting", "",
          "Except where noted, the settings are 512×512, 5 s, 20 steps, reuse 2 and quality first (the form's and the API's defaults). "
          "The compute mode, when not given, is the Mac's own (the int8 cache on a Mac that can use it), and "
          "the mode actually used is in the “Settings actually used” table. The prompt and seed (7) are the same throughout.", "",
          "- **Generation time**: the value the app recorded on the video (from the start of generation to the end of encoding). With more than one video, the time they all took.",
          "- **Peak**: the largest memory use of the app while generating (phys_footprint), and the stage it was in.",
          "- **Plan**: the peak the engine estimated before generating.", "",
          "| Setting | Result | Generation time | of which text | of which denoise | of which VAE and encode | Peak | Plan | Output |",
          "|---|---|---|---|---|---|---|---|---|"]
for r in records:
    videos = r.get("videos") or []
    generation = videos[0].get("generation_seconds") if len(videos) == 1 else None
    value, where = peak(r)
    plan = r.get("plan")
    result = result_text(r)
    lines.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
        r["label"], result,
        time_text(generation or r.get("wall_seconds")) if r.get("wall_seconds") else "—",
        time_text(seconds(r, "tokenizer", "text encoder", "refine", "video encoder", "vision", "Qwen")) if r.get("phases") else "—",
        time_text(seconds(r, "precompute", "load transformer", "denoise")) if r.get("phases") else "—",
        time_text(seconds(r, "audio VAE", "video VAE", "encode", "upscal")) if r.get("phases") else "—",
        "%.2f GiB (%s)" % (value, stage_text(where)) if value else "—",
        "%.1f GiB (%s)" % (plan["gib"], stage_text(plan["stage"])) if plan else "—",
        output_text(r)))

columns = ["text encoder", "denoise enqueue", "video VAE load", "encode"]
lines += ["", "## Memory by stage", "",
          "The largest figure the engine recorded for each stage (GiB). For settings that make more than one video, the largest for each stage. "
          "“Before generation” and “After generation” are the app's use when not generating (5 s after generating).", "",
          "| Setting | Text encoder | Denoise | Video VAE | Encode | Before generation | After generation | Swap (before→after) |",
          "|---|---|---|---|---|---|---|---|"]
for r in records:
    stages = r.get("stage_peaks_gib") or {}
    denoise = max(stages.get("denoise enqueue", 0), stages.get("denoise", 0))
    cells = [stages.get("text encoder"), denoise or None, stages.get("video VAE load"), stages.get("encode")]
    lines.append("| %s | %s | %s | %s | %s |" % (
        r["label"], " | ".join("%.2f" % c if c else "—" for c in cells),
        "%.2f" % r["idle_before_gib"] if r.get("idle_before_gib") is not None else "—",
        "%.2f" % r["idle_after_gib"] if r.get("idle_after_gib") is not None else "—",
        "%.1f→%.1f" % (r.get("swap_before_gib") or 0, r.get("swap_after_gib") or 0)))

lines += ["", "## Settings actually used", "",
          "The values the app recorded on the video.", "",
          "| Setting | Compute mode | Speed mode | reuse | Steps | Frames | CCV calls | latent SHA-256 (first 16 digits) |",
          "|---|---|---|---|---|---|---|---|"]
for r in records:
    for video in (r.get("videos") or [])[:1]:
        made = video.get("as_made") or {}
        lines.append("| %s | %s | %s | %s | %s | %s | %s | `%s` |" % (
            r["label"], made.get("compute_mode"), made.get("speed_mode"), made.get("reuse"), made.get("steps"),
            made.get("frames"), made.get("ccv_calls"), video.get("latent_sha256", "—")))

if failed or skipped or refused or any(r.get("log_notes") or r.get("fallback") for r in records):
    lines += ["", "## Failures, skips and warnings in the log", ""]
    for r in records:
        problems = [r.get("error"), r.get("error_message")] if not r["ok"] else []
        problems = [p for p in problems if p]
        if r.get("skipped"):
            problems = ["Skipped: " + r["skipped"]]
        if r.get("fallback"):
            problems.append("no int8 cache, so generated with %s" % r["fallback"])
        if not problems and not r.get("log_notes"):
            continue
        lines.append("- **%s** (`%s`)%s" % (r["label"], r["name"], ": " + " / ".join(problems) if problems else ""))
        for note in r.get("log_notes") or []:
            lines.append("  - log: `%s`" % note.replace("`", "'"))

if sheet:
    thumbs = os.path.join(work, "thumbs")
    shutil.rmtree(thumbs, ignore_errors=True)
    os.makedirs(thumbs, exist_ok=True)
    shown = []
    for r in records:
        for video in (r.get("videos") or [])[:1]:
            target = os.path.join(thumbs, "%02d.png" % len(shown))
            middle = max(0, (video.get("frames") or 2) // 2)
            shell("ffmpeg", "-v", "error", "-y", "-i", here(video["path"]), "-vf",
                  "select=eq(n\\,%d),scale=192:192:force_original_aspect_ratio=decrease,"
                  "pad=192:192:(ow-iw)/2:(oh-ih)/2" % middle, "-vframes", "1", target)
            if os.path.exists(target):
                shown.append(r["label"])
    if shown:
        columns_count = 6
        rows = (len(shown) + columns_count - 1) // columns_count
        shell("ffmpeg", "-v", "error", "-y", "-i", os.path.join(thumbs, "%02d.png"), "-vf",
              "tile=%dx%d" % (columns_count, rows), "-frames:v", "1", "-q:v", "3", sheet)
        lines += ["", "## Checking the videos", "",
                  "A sheet of the middle frame of each video, in this order from the top left to the right (`%s`)."
                  % sheet.replace(os.path.expanduser("~"), "~"), ""]
        lines += ["%d. %s" % (index + 1, label) for index, label in enumerate(shown)]
    else:
        lines += ["", "## Checking the videos", "", "No sheet of frames was made (there is no ffmpeg, or the videos are not in this work folder)."]

lines += ["", "## Where the records are", "",
          "`%s`: `results.jsonl` (one record a line), `app.log` (the app's and the engine's output), "
          "`home/` (the detached home: projects, videos, latents)." % work.replace(os.path.expanduser("~"), "~")]
open(report, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print("wrote", report, "-", len(ok), "ok,", len(failed), "failed,", len(refused), "refused,", len(skipped), "skipped")
