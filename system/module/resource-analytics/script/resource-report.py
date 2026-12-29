"""Rank programs by the resources they used, from atop logs and power-log energy counters.

Energy per program is an estimate: CPU package energy above the idle floor in each atop
interval, split by each program's share of the CPU time used during that interval.

By unit, CPU time, disk and memory come from the kernel's cgroup counters, which include
every thread and child of a unit, even short-lived ones: disk is block I/O, writeback
included, and memory leaves out page cache. "kernel" is what no unit accounts for: kernel
threads, interrupts, and I/O and memory charged to no cgroup. Network is always per process
(netatop), and so is everything by process name.
"""

import argparse
import csv
import datetime
import itertools
import json
import os
import re
import statistics
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

ATOP = os.environ.get("ATOP_BIN", "atop")
GAP = 180  # Max seconds between power samples to count the energy in between (suspend, shutdown)
MAX_ZONE_WATTS = (
    500  # Reject reboot-induced negative deltas in legacy logs without boot_id
)
METRICS = {
    "energy": ("Est. CPU energy", "Wh"),
    "cpu": ("CPU time", "h"),
    "read": ("Disk read", "GB"),
    "write": ("Disk written", "GB"),
    "sent": ("Network sent", "GB"),
    "received": ("Network received", "GB"),
    "rss_avg": ("Avg memory while running", "GB"),
    "rss_peak": ("Peak memory", "GB"),
}


def parse_args():
    parser = argparse.ArgumentParser(prog="resource-report", description=__doc__)
    parser.add_argument(
        "--days", type=int, default=30, help="period to analyse (default: 30)"
    )
    parser.add_argument(
        "--top", type=int, default=15, help="rows per ranking (default: 15)"
    )
    parser.add_argument(
        "--by",
        choices=["unit", "cmd"],
        default="unit",
        help="group by systemd unit / uwsm app (default) or by process name",
    )
    parser.add_argument(
        "--sort", choices=list(METRICS), help="print a single ranking by this metric"
    )
    parser.add_argument(
        "--csv", type=Path, help="also write every group with all metrics to this CSV"
    )
    parser.add_argument("--atop-dir", type=Path, default=Path("/var/log/atop"))
    parser.add_argument("--power-dir", type=Path, default=Path("/var/log/power"))
    return parser.parse_args()


def in_period(path, prefix, cutoff):
    match = re.fullmatch(prefix + r"_(\d{8})(\.jsonl)?", path.name)
    if not match:
        return False
    day = datetime.datetime.strptime(match.group(1), "%Y%m%d").date()
    return day >= datetime.date.fromtimestamp(cutoff)


def unit_name(cgroup):
    """Systemd unit of a cgroup path, without uwsm/systemd-run random suffixes."""
    if not cgroup or cgroup == "-":
        return "unknown"
    if cgroup == "/":  # Kernel threads, nothing else on a systemd system
        return "kernel"
    parts = cgroup.strip("/").split("/")
    units = [part for part in parts if re.search(r"\.(scope|service|slice)$", part)]
    unit = units[-1] if units else parts[-1]  # Not a sub-cgroup a unit made for itself
    if unit.endswith(
        ".slice"
    ):  # Units that ended during the interval, by cgroup counters
        return unit
    unit = re.sub(r"(@[^.]*)?\.(scope|service|slice)$", "", unit)
    unit = re.sub(
        r"-([0-9a-f]{6,}|\d+)$", "", unit
    )  # app-…-<random>.scope, session-3.scope
    unit = re.sub(r"^app-((Hyprland|niri)-)?", "", unit)
    return unit or "kernel"


def load_power(power_dir, cutoff):
    """Energy segments (start, end, package J, psys J, on battery W or None) between power samples."""
    samples = []
    if power_dir.is_dir():
        for path in sorted(power_dir.iterdir()):
            if in_period(path, "power", cutoff):
                with path.open() as lines:
                    samples += [json.loads(line) for line in lines if line.strip()]
    samples.sort(key=lambda sample: sample["t"])
    segments = []
    for previous, current in itertools.pairwise(samples):
        dt = current["t"] - previous["t"]
        if not 0 < dt <= GAP:
            continue
        prev_boot = previous.get("boot")
        curr_boot = current.get("boot")
        if prev_boot and curr_boot and prev_boot != curr_boot:
            continue
        energy = defaultdict(float)
        invalid = False
        for zone, now in current.get("rapl", {}).items():
            before = previous.get("rapl", {}).get(zone)
            if not before:
                continue
            delta = now["uj"] - before["uj"]
            if (
                delta < 0
            ):  # Counter wrapped around (or host rebooted in logs lacking boot_id)
                delta += now["max"]
                if delta / (dt * 1e6) > MAX_ZONE_WATTS:
                    invalid = True
                    break
            kind = "package" if now["name"].startswith("package") else now["name"]
            energy[kind] += delta / 1e6
        if invalid:
            continue
        battery = current.get("bat")
        discharging = battery and battery.get("status") == "Discharging"
        segments.append(
            (
                previous["t"],
                current["t"],
                energy["package"],
                energy.get("psys"),
                battery["uw"] / 1e6 if discharging else None,
            )
        )
    return segments


def idle_floor(segments):
    """Package power the system draws when idle: 5th percentile of package power."""
    powers = sorted(package / (end - start) for start, end, package, _, _ in segments)
    return powers[len(powers) // 20] if powers else 0.0


def energy_between(segments, start, end):
    """Package joules and covered seconds of the segments overlapping [start, end]."""
    joules = seconds = 0.0
    for seg_start, seg_end, package, _, _ in segments:
        overlap = min(end, seg_end) - max(start, seg_start)
        if overlap > 0:
            joules += package * overlap / (seg_end - seg_start)
            seconds += overlap
    return joules, seconds


def atop_samples(atop_dir, cutoff):
    """Yield (atop sample, whether it follows the previous one, whether to count it).

    Each atop run's first sample covers the time since boot: not counted, but it gives
    cumulative cgroup counters."""
    for path in sorted(atop_dir.iterdir()) if atop_dir.is_dir() else []:
        if not in_period(path, "atop", cutoff):
            continue
        result = subprocess.run(
            [ATOP, "-r", str(path), "-J", "CPU,MEM,CGR,PRG,PRC,PRM,PRD,PRN"],
            check=False,
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            print(f"Skipping {path}: {result.stderr.strip()}", file=sys.stderr)
            continue
        previous = None
        for line in result.stdout.splitlines():
            if not line.strip():
                continue
            sample = json.loads(line)
            start = sample["timestamp"] - sample["elapsed"]
            continuous = previous is not None and abs(start - previous) <= 2
            previous = sample["timestamp"]
            yield sample, continuous, continuous and sample["timestamp"] >= cutoff


class DiskIo:
    """Per-process disk bytes per interval, without counting reaped children twice.

    Linux adds a reaped child's whole I/O to its parent's counters, so a child already
    counted while alive would be counted again on its parent: subtract its lifetime
    total from the parent's interval once it ended.
    """

    def __init__(self):
        self.lifetime = {}  # (pid, start time) → [read, written] bytes seen so far
        self.parent = {}  # (pid, start time) → parent pid

    def interval(self, sample, threads):
        info = {
            process["pid"]: process
            for process in sample.get("PRG", [])
            if process["pid"] not in threads
        }

        def life(pid):
            return (pid, info[pid].get("btime") if pid in info else None)

        io = {
            process["pid"]: [
                process["rsz"] * 512,
                max(process["wsz"] - process.get("cwsz", 0), 0) * 512,
            ]
            for process in sample.get("PRD", [])
            if process["pid"] not in threads
        }
        for pid, (read, written) in io.items():
            key = life(pid)
            total = self.lifetime.setdefault(key, [0, 0])
            total[0] += read
            total[1] += written
            self.parent[key] = info.get(pid, {}).get("ppid")
        current = {life(pid) for pid in info if info[pid].get("state") != "E"}
        for key in [key for key in self.lifetime if key not in current]:
            total = self.lifetime.pop(key)
            parent = io.get(self.parent.pop(key, None))
            if parent:
                parent[0] = max(parent[0] - total[0], 0)
                parent[1] = max(parent[1] - total[1], 0)
        return io


def group_names(sample, by, seen):
    """Group of each process in a sample, and the thread IDs to skip.

    atop lists every thread on its own besides its process, without a cgroup: its CPU time,
    disk and network are already in its process' totals, and its memory is the whole process'.
    Exited processes (from process accounting) have no cgroup either: they take the unit
    they had when last seen alive, else their parent's.
    """
    processes = [
        process for process in sample.get("PRG", []) if process.get("isproc", 1)
    ]
    threads = {
        process["pid"]
        for process in sample.get("PRG", [])
        if not process.get("isproc", 1)
    }
    if by == "cmd":
        return {process["pid"]: process["cmd"] for process in processes}, threads
    names, exited = {}, {}
    for process in processes:
        if process.get("state") == "E" and process.get("cgroup") in (None, "", "-"):
            exited[process["pid"]] = process
        else:
            names[process["pid"]] = unit_name(process.get("cgroup"))
    seen.update(names)

    def resolve(pid, depth=0):
        if pid in names:
            return names[pid]
        if pid in exited and depth < 32:
            names[pid] = seen.get(pid) or resolve(exited[pid].get("ppid"), depth + 1)
            return names[pid]
        return seen.get(pid, "exited, unknown")

    for pid in exited:
        resolve(pid)
    return names, threads


class CgroupCounters:
    """Per-unit CPU seconds, disk bytes read and written, and memory of each sample, by cgroup.

    cgroup v2 counters include descendants, so each cgroup keeps what its children don't
    account for. The root cgroup counts the whole system, so what it keeps is the kernel's own
    work. A cgroup removed during an interval leaves its last usage in its parent: it goes back
    to the units ended then (by their previous usage, if several), else stays the parent's (a
    slice: units started and ended between two samples).

    atop gives each cgroup's counters since the previous sample, matched by path only: a unit
    stopped and started again in between (service restart, new login) would get a negative
    difference. Cumulative counters are kept from each atop run's first sample to recover it.
    """

    def __init__(self):
        self.total = {}  # Path → cumulative [CPU s, read B, written B], None if undefined
        self.last = {}  # Path → counters of the previous interval

    @staticmethod
    def counters(cgroup):
        def defined(
            *values,
        ):  # atop: -1, other negatives are differences of a recreated cgroup
            return all(value is not None and value != -1 for value in values)

        return [
            (cgroup["utime"] + cgroup["stime"]) / 1e6
            if defined(cgroup["utime"], cgroup["stime"])
            else None,
            *(
                cgroup[field] if defined(cgroup[field]) else None
                for field in ("diskrbytes", "diskwbytes")
            ),
        ]

    def interval(self, sample, continuous):
        """Usage by unit of a sample, None if it has no cgroups (atop < 2.11, cgroup v1)."""
        cgroups = {cgroup["path"]: cgroup for cgroup in sample.get("CGR", [])}
        if "/" not in cgroups:
            self.total, self.last = {}, {}
            return None
        deltas, totals, recreated = {}, {}, set()
        for path, cgroup in cgroups.items():
            delta, total = [], []
            before = self.total.get(path) if continuous else None
            for index, value in enumerate(self.counters(cgroup)):
                if value is None:  # Undefined (controller disabled): left to the parent
                    delta.append(0.0)
                    total.append(None)
                    continue
                if (
                    not continuous
                ):  # First sample of an atop run: since the cgroup was created
                    previous = 0.0
                else:  # Unseen before: atop also gives everything since the cgroup was created
                    previous = (
                        before[index] if before and before[index] is not None else None
                    )
                if previous is None:
                    delta.append(value)
                    total.append(value)
                elif (
                    value < 0
                ):  # Stopped and started again: all its new usage is in this interval
                    recreated.add(path)
                    delta.append(max(previous + value, 0.0))
                    total.append(max(previous + value, 0.0))
                else:
                    delta.append(value)
                    total.append(previous + value)
            deltas[path], totals[path] = delta, total
        ended = {path for path in self.last if path not in cgroups} | recreated
        last = self.last
        self.total, self.last = totals, deltas
        if not continuous:
            return None

        def parent(path):
            return path.rsplit("/", 1)[0] or "/"

        remaining = {path: list(delta) for path, delta in deltas.items()}
        for path, delta in deltas.items():
            if path != "/" and parent(path) in remaining:
                remaining[parent(path)] = [
                    total - used for total, used in zip(remaining[parent(path)], delta)
                ]
        usage = defaultdict(lambda: [0.0] * 4)
        for path, values in remaining.items():
            heirs = [
                child for child in ended if child != path and parent(child) == path
            ]
            if (
                path == "/" or not heirs
            ):  # The root keeps it all: kernel work can't be told apart
                heirs = [path]
            for index, value in enumerate(values):
                weights = [last.get(heir, [0.0] * 3)[index] for heir in heirs]
                if not sum(weights):
                    weights = [1.0] * len(heirs)
                for heir, weight in zip(heirs, weights):
                    usage[unit_name(heir)][index] += (
                        max(value, 0.0) * weight / sum(weights)
                    )

        own = {path: self.memory(cgroup) for path, cgroup in cgroups.items()}
        system = sample.get("MEM")
        if (
            system
        ):  # The root has no memory counters: take used memory without page cache
            own["/"] = (
                system["physmem"]
                - system["freemem"]
                - system["buffermem"]
                - system["cachemem"]
                + system["shmem"]
            )
        for path, cgroup in cgroups.items():
            if path != "/" and parent(path) in own:
                own[parent(path)] -= self.memory(cgroup)
        for path, memory in own.items():
            usage[unit_name(path)][3] += max(memory, 0.0)
        return usage

    @staticmethod
    def memory(cgroup):
        """Memory without page cache: shared memory is still in use."""
        current, cache = cgroup["memcurrent"], cgroup["memfile"] - cgroup["memshmem"]
        return (
            current - max(cache, 0) if current >= 0 and cgroup["memfile"] >= 0 else 0.0
        )


def aggregate(args):
    cutoff = datetime.datetime.now().timestamp() - args.days * 86400
    segments = load_power(args.power_dir, cutoff)
    floor = idle_floor(segments)
    groups = defaultdict(lambda: defaultdict(float))
    present = defaultdict(int)
    covered = 0
    first = last = None
    netatop = False
    disk = DiskIo()
    seen = {}  # Last known group of each live PID, for processes that exit later
    cgroups = CgroupCounters()
    for sample, continuous, counted in atop_samples(args.atop_dir, cutoff):
        usage = cgroups.interval(sample, continuous) if args.by == "unit" else None
        if not counted:
            continue
        hertz = sample["CPU"]["hertz"]
        start, end = sample["timestamp"] - sample["elapsed"], sample["timestamp"]
        first, last = first or start, end
        covered += sample["elapsed"]
        names, threads = group_names(sample, args.by, seen)

        def key(process):
            return names.get(process["pid"], process["cmd"])

        def own(label):
            return [
                process
                for process in sample.get(label, [])
                if process["pid"] not in threads
            ]

        if usage:
            cpu = {name: values[0] for name, values in usage.items()}
            for name, (_, read, written, _) in usage.items():
                groups[name]["read"] += read
                groups[name]["write"] += written
        else:
            cpu = defaultdict(float)
            for process in own("PRC"):
                cpu[key(process)] += (process["utime"] + process["stime"]) / hertz
            for pid, (read, written) in disk.interval(sample, threads).items():
                name = names.get(pid, str(pid))
                groups[name]["read"] += read
                groups[name]["write"] += written
        total_cpu = sum(cpu.values())
        joules, seconds = energy_between(segments, start, end)
        active = max(joules - floor * seconds, 0.0)
        for name, used in cpu.items():
            groups[name]["cpu"] += used
            if total_cpu:
                groups[name]["energy"] += active * used / total_cpu
        for process in own("PRN"):
            netatop = True
            groups[key(process)]["sent"] += int(process["tcpssz"]) + int(
                process["udpssz"]
            )
            groups[key(process)]["received"] += int(process["tcprsz"]) + int(
                process["udprsz"]
            )
        rss = defaultdict(float)
        if usage:
            for name, values in usage.items():
                rss[name] = values[3]
        else:
            for process in own("PRM"):
                rss[key(process)] += process["rmem"] * 1024
        for name, size in rss.items():
            if size:
                present[name] += 1
                groups[name]["rss_sum"] += size
                groups[name]["rss_peak"] = max(groups[name]["rss_peak"], size)
    for name, metrics in groups.items():
        metrics["rss_avg"] = (
            metrics.pop("rss_sum", 0.0) / present[name] if present[name] else 0.0
        )
    return groups, segments, floor, covered, first, last, netatop


def scaled(metric, value):
    unit = METRICS[metric][1]
    return value / {"Wh": 3600, "h": 3600, "GB": 1e9}[unit]


def print_ranking(groups, metric, top):
    label, unit = METRICS[metric]
    ranked = sorted(groups.items(), key=lambda item: item[1][metric], reverse=True)
    ranked = [(name, metrics) for name, metrics in ranked if metrics[metric] > 0][:top]
    if not ranked:
        return
    total = sum(metrics[metric] for metrics in groups.values())
    share = metric not in ("rss_avg", "rss_peak")
    print(f"\n{label} ({unit})")
    width = max(len(name) for name, _ in ranked)
    for name, metrics in ranked:
        value = scaled(metric, metrics[metric])
        percent = f"  {100 * metrics[metric] / total:5.1f} %" if share and total else ""
        print(f"  {name:<{width}}  {value:10.3f}{percent}")


def print_summary(segments, floor, covered, first, last, netatop):
    fmt = "%Y-%m-%d %H:%M"
    span = f"{datetime.datetime.fromtimestamp(first):{fmt}} → {datetime.datetime.fromtimestamp(last):{fmt}}"
    print(f"Period: {span}, {covered / 3600:.0f} h recorded by atop")
    if segments:
        seconds = sum(end - start for start, end, *_ in segments)
        package = sum(seg[2] for seg in segments)
        print(
            f"CPU package: {package / 3600:.1f} Wh, avg {package / seconds:.1f} W, idle floor {floor:.1f} W"
        )
        psys = [seg for seg in segments if seg[3] is not None]
        if psys:
            print(
                f"Platform (psys): avg {sum(s[3] for s in psys) / sum(s[1] - s[0] for s in psys):.1f} W"
            )
        battery = [seg[4] for seg in segments if seg[4] is not None]
        if battery:
            hours = (
                len(battery)
                * statistics.mean(end - start for start, end, *_ in segments)
                / 3600
            )
            print(
                f"On battery: {hours:.0f} h, avg draw {statistics.mean(battery):.1f} W"
            )
    else:
        print("No power samples: energy estimates are unavailable")
    if not netatop:
        print("No netatop data: network rankings are unavailable")


def main():
    args = parse_args()
    groups, segments, floor, covered, first, last, netatop = aggregate(args)
    if not groups:
        sys.exit(f"No atop samples in the last {args.days} days under {args.atop_dir}")
    print_summary(segments, floor, covered, first, last, netatop)
    for metric in [args.sort] if args.sort else METRICS:
        print_ranking(groups, metric, args.top)
    if args.csv:
        with args.csv.open("w", newline="") as output:
            writer = csv.writer(output)
            writer.writerow(
                [args.by] + [f"{metric}_{METRICS[metric][1]}" for metric in METRICS]
            )
            for name, metrics in sorted(
                groups.items(), key=lambda item: -item[1]["energy"]
            ):
                writer.writerow(
                    [name] + [f"{scaled(m, metrics[m]):.6f}" for m in METRICS]
                )
        print(f"\nWrote {args.csv}")


if __name__ == "__main__":
    main()
