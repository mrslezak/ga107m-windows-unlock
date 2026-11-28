#!/usr/bin/env python3
"""Build a machine profile JSON from a GA107M or GA104 probe REPORT.TXT.

Usage:
  python tools/make_profile.py --report <RUNxx/REPORT.TXT> --output <profile.json>
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
from pathlib import Path

HEX_RE = r"(?:0x)?[0-9a-f]+"


def to_hex(token: str) -> str:
    return f"0x{int(token, 16):x}"


def find_last(text: str, pattern: str, label: str) -> re.Match[str]:
    matches = list(re.finditer(pattern, text, flags=re.IGNORECASE))
    if not matches:
        raise ValueError(f"Missing {label} in report")
    return matches[-1]


def parse_config_dwords(text: str) -> list[int]:
    dwords: list[int | None] = [None] * 64
    for match in re.finditer(
        r"config\[([0-9a-f]{2})\]=([0-9a-f]{8}) ([0-9a-f]{8}) ([0-9a-f]{8}) ([0-9a-f]{8})",
        text,
        flags=re.IGNORECASE,
    ):
        base = int(match.group(1), 16)
        if base > 0xF0 or base % 16:
            raise ValueError("Invalid config dump offset")
        for idx in range(4):
            dwords[(base // 4) + idx] = int(match.group(2 + idx), 16)
    if any(value is None for value in dwords):
        raise ValueError("Config dump is incomplete; expected 64 dwords")
    return [int(v) for v in dwords]


def validate_ga104(profile: dict, text: str, dwords: list[int]) -> None:
    """Require a complete shared-core probe, not a discovery-only report."""
    finals = re.findall(r"FINAL status=((?:0x)?[0-9a-f]+) stage=cold-after-decode attempted=0 driver_release=0 clean=1", text, re.I)
    if len(finals) != 1 or int(finals[0], 16) != 0:
        raise ValueError("GA104 requires a successful Step 1 PROBE report (rerun option 3; discovery-only reports lack required config/GOP/FWSEC data)")
    if "FWSEC descriptor:" not in text or "FWSEC parse: not found" in text.split("CHECK stage=decode-enable")[-1]:
        raise ValueError("GA104 probe did not parse a usable FWSEC descriptor")
    if dwords[0] & 0xFFFF != 0x10DE or not 0 < dwords[0] >> 16 < 0xFFFF or dwords[11] in (0, 0xFFFFFFFF):
        raise ValueError("Report does not identify a valid NVIDIA PCI device/subsystem")
    if dwords[2] >> 24 != 3 or (dwords[3] >> 16) & 0x7F or dwords[1] & 4 or not dwords[1] & 2 or dwords[12] & 1:
        raise ValueError("GA104 requires display endpoint, MEM enabled, BME and ROM disabled")
    if profile["bar0"]["size"] != "0x1000000":
        raise ValueError("GA104 requires a 16 MiB BAR0")
    locations = set(re.findall(r"target BDF=(\d+):(\d+):(\d+)\.(\d+)", text))
    if len(locations) != 1:
        raise ValueError("Missing or ambiguous GA104 target PCI location")
    profile["board"]["bdf"] = dict(zip(("segment", "bus", "device", "function"), map(int, locations.pop())))
    parents = set(re.findall(r"GOP PCI parent: status=(?:0x)?0 id=(0x[0-9a-f]+) subsystem=(0x[0-9a-f]+) bdf=(\d+):(\d+):(\d+)\.(\d+)", text, re.I))
    if len(parents) != 1 or int(next(iter(parents))[0], 16) & 0xFFFF != 0x8086:
        raise ValueError("GA104 requires one independent physical Intel GOP parent; use hybrid graphics mode")
    parent = parents.pop()
    profile["igpu"] = {"id": to_hex(parent[0]), "subsystem": to_hex(parent[1]),
                       "bdf": dict(zip(("segment", "bus", "device", "function"), map(int, parent[2:])))}
    for bdf in (profile["board"]["bdf"], profile["igpu"]["bdf"]):
        if any(not 0 <= bdf[k] <= maximum for k, maximum in zip(("segment", "bus", "device", "function"), (65535, 255, 31, 7))):
            raise ValueError("Invalid PCI location")
    pins = {k: int(v, 16) for k, v in profile["cold_pins"].items()}
    if any(v == 0xFFFFFFFF for v in pins.values()) or pins["chip"] != 0xB74000A1:
        raise ValueError("Invalid or non-GA104 cold registers")
    if (pins["gfw_plm"], pins["gfw_boot"], pins["gfw_cpuctl"], pins["wpr2_hi"], pins["feat_plm"]) != (0x8B8F, 0x3FF, 0x10, 0, 0xFFFFFF8F):
        raise ValueError("Cold firmware state is incompatible with the shared transaction")
    if not pins["ss0"] or pins["ss0"] & 0x88888888 or pins["ss1"] > 15 or not 0 < pins["memory"] <= 0x10000:
        raise ValueError("Invalid GA104 entry selectors or memory size")
    # Follow the captured capability chain; select an immutable header pin.
    pointer, seen, caps = dwords[13] & 0xFF, set(), {}
    while pointer:
        if pointer < 0x40 or pointer > 0xFC or pointer % 4 or pointer in seen:
            raise ValueError("Invalid PCI capability chain")
        seen.add(pointer)
        header = dwords[pointer // 4]
        cap_id = header & 0xFF
        if cap_id in (1, 5, 0x10, 0x11):
            if cap_id in caps:
                raise ValueError("Duplicate PCI capability")
            caps[cap_id] = pointer
        elif cap_id != 9:
            raise ValueError("Unsupported PCI capability")
        pointer = (header >> 8) & 0xFF
    if 1 not in caps or 0x10 not in caps or not dwords[1] & 0x100000:
        raise ValueError("GA104 requires power management and PCIe capabilities")
    offset = caps.get(0x11, caps[0x10])
    profile["config_pin"] = {"offset": offset, "value": f"0x{dwords[offset // 4]:x}"}
    profile["gpu_family"] = "GA104"
    profile["hardware_validated"] = False


def parse_profile(report_path: Path, gpu_family: str = "GA107M") -> dict:
    raw = report_path.read_bytes()
    text = raw.decode("utf-8", errors="replace")
    if gpu_family == "GA104" and "GA104 preflight complete=" in text:
        raise ValueError("Legacy discovery report is incomplete for unlock; rerun wizard option 3 to capture the full PROBE REPORT.TXT")

    pins = find_last(
        text,
        rf"preflight pins for profile transcription: chip=({HEX_RE}) gfw_plm=({HEX_RE}) gfw_boot=({HEX_RE}) gfw_cpuctl=({HEX_RE}) wpr2_hi=({HEX_RE}) feat_plm=({HEX_RE}) memory=({HEX_RE}) ss0=({HEX_RE}) ss1=({HEX_RE})",
        "preflight pins",
    )
    prom = find_last(text, r"PROM sha256=([0-9a-f]{64})", "PROM sha256")
    bar = find_last(
        text,
        rf"bar0 (?:latched|observed): base=({HEX_RE}) size=({HEX_RE})",
        "BAR0",
    )

    config_text = text
    if gpu_family == "GA104":
        # Never fill a truncated final snapshot with dwords from an earlier one.
        config_text = "config[00]=" + text.rsplit("config[00]=", 1)[-1]
    dwords = parse_config_dwords(config_text)
    board_id = dwords[0]
    class_dword = dwords[2]
    subsystem = dwords[0x2C // 4]

    igpu_matches = [
        m
        for m in re.finditer(
            r"GOP PCI parent: status=(?:0x)?0 id=(0x[0-9a-f]+) subsystem=(0x[0-9a-f]+) bdf=(\d+):(\d+):(\d+)\.(\d+)",
            text,
            flags=re.IGNORECASE,
        )
    ]
    igpu_id = None
    igpu_subsystem = None
    for match in igpu_matches:
        pid = int(match.group(1), 16)
        seg = int(match.group(3))
        bus = int(match.group(4))
        dev = int(match.group(5))
        fn = int(match.group(6))
        if (pid & 0xFFFF) == 0x8086 and seg == 0 and bus == 0 and dev == 2 and fn == 0:
            igpu_id = to_hex(match.group(1))
            igpu_subsystem = to_hex(match.group(2))
            break
    if gpu_family != "GA104" and (igpu_id is None or igpu_subsystem is None):
        raise ValueError("Could not infer Intel GOP parent (00:00:02.0) from report")

    chip = to_hex(pins.group(1))
    if int(chip, 16) == 0xFFFFFFFF:
        raise ValueError("Cold pins still erased-flash; run a decode-enabled probe and retry")

    ss1 = to_hex(pins.group(9))
    recommended = "entryLatchedSs1Preserve"
    if int(ss1, 16) <= 0xF:
        recommended = "entryLatchedSs1Full"

    profile = {
        "schema_version": 1,
        "report_path": str(report_path),
        "report_sha256": hashlib.sha256(raw).hexdigest(),
        "board": {
            "id": f"0x{board_id:x}",
            "subsystem": f"0x{subsystem:x}",
            "class_dword": f"0x{class_dword:x}",
            "target_pci_id": f"0x{board_id:x}",
        },
        "igpu": {
            "id": igpu_id,
            "subsystem": igpu_subsystem,
        },
        "bar0": {
            "base": to_hex(bar.group(1)),
            "size": to_hex(bar.group(2)),
        },
        "prom_sha256": prom.group(1).lower(),
        "cold_pins": {
            "chip": chip,
            "gfw_plm": to_hex(pins.group(2)),
            "gfw_boot": to_hex(pins.group(3)),
            "gfw_cpuctl": to_hex(pins.group(4)),
            "wpr2_hi": to_hex(pins.group(5)),
            "feat_plm": to_hex(pins.group(6)),
            "memory": to_hex(pins.group(7)),
            "ss0": to_hex(pins.group(8)),
            "ss1": ss1,
        },
        "recommended_stock_profile": recommended,
    }
    if gpu_family == "GA104":
        validate_ga104(profile, text, dwords)
    elif int(chip, 16) == 0xB74000A1:
        raise ValueError("GA104 report requires --gpu-family GA104")
    return profile


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--report", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--gpu-family", choices=("GA107M", "GA104"), default="GA107M")
    args = parser.parse_args()

    profile = parse_profile(args.report.resolve(), args.gpu_family)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(profile, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote profile: {args.output}")
    print(f"Board ID: {profile['board']['id']}  Subsystem: {profile['board']['subsystem']}")
    print(f"Recommended stock profile: {profile['recommended_stock_profile']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
