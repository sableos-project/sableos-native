#!/usr/bin/env python3
"""Makes the carriers' APNs for the image from Android's own lists.

  apns.py APNS_FULL_CONF.xml CARRIER_LIST.textpb MORE.xml [FIRST.xml] >apns-conf.xml

Android knows some carriers only by a number of its own, which the second list
explains by what is on the SIM. Here they get the network's code and what tells
the carrier's SIMs, as the other entries have. MORE has the networks that
Android's lists do not; what FIRST has goes before all.
"""

import re
import sys
import xml.etree.ElementTree as ET

KEEP = (
    "carrier mcc mnc apn user password proxy port mmsc mmsproxy mmsport type protocol roaming_protocol authtype"
    " mvno_type mvno_match_data carrier_enabled"
).split()
KINDS = {"gid1": "gid", "spn": "spn", "imsi_prefix_xpattern": "imsi"}
LICENCE = """
Copyright 2006, The Android Open Source Project

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.

Changed by SableOS's apns.py. The entries after the mark come from GNOME's
mobile-broadband-provider-info, which is in the public domain.
"""


def carriers(text):
    """A carrier's number: the SIMs that are its own, as (network, kind, value)."""
    found, number, one = {}, None, None
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("canonical_id:"):
            number = line.split()[1]
        elif line == "carrier_attribute {":
            one = {}
        elif line == "}" and one is not None:
            networks = one.pop("mccmnc_tuple", [])
            # Those told by two things at once, or by one that is not read here, are left out.
            if not one:
                found.setdefault(number, []).extend((n, None, None) for n in networks)
            elif len(one) == 1 and (kind := KINDS.get(next(iter(one)))):
                values = next(iter(one.values()))
                found.setdefault(number, []).extend((n, kind, v) for n in networks for v in values)
            one = None
        elif one is not None and (field := re.fullmatch(r'(\w+): "(.*)"', line)):
            one.setdefault(field[1], []).append(field[2])
    return found


def entry(source, **more):
    values = {key: source.get(key) for key in KEEP if source.get(key)} | more
    # Some have the word where others have nothing.
    for key in ("user", "password"):
        if values.get(key, "").lower() == "none":
            del values[key]
    return values


def main():
    full, numbers, more, *first = sys.argv[1:]
    with open(numbers, encoding="utf-8") as file:
        known = carriers(file.read())
    named, numbered = [], []
    for apn in ET.parse(full).getroot().iter("apn"):
        if apn.get("mcc"):
            named.append(entry(apn))
            continue
        for network, kind, value in known.get(apn.get("carrier_id"), []):
            which = {"mvno_type": kind, "mvno_match_data": value} if kind else {}
            numbered.append(entry(apn, mcc=network[:3], mnc=network[3:], **which))
    ours = [entry(a) for path in first for a in ET.parse(path).getroot().iter("apn")] + named + numbered
    networks = {(a["mcc"], a["mnc"]) for a in ours if "mvno_type" not in a}
    others = [entry(a) for a in ET.parse(more).getroot().iter("apn") if (a.get("mcc"), a.get("mnc")) not in networks]
    if len(named) < 1000 or not numbered or not others:
        sys.exit("The lists of APNs are not as expected")

    root = ET.Element("apns", version="8")
    root.append(ET.Comment(LICENCE))
    for values in ours:
        ET.SubElement(root, "apn", values)
    root.append(ET.Comment(" From mobile-broadband-provider-info "))
    for values in others:
        ET.SubElement(root, "apn", values)
    ET.indent(root, "\t")
    sys.stdout.reconfigure(encoding="utf-8")
    print('<?xml version="1.0" encoding="utf-8"?>')
    print(ET.tostring(root, encoding="unicode"))


if __name__ == "__main__":
    main()
