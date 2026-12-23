#!/usr/bin/env python3
"""Generate the bundled airport table (Plan OK P0, decision 7).

Run by hand, never in CI. The output is committed:
OpenGlasses/Sources/Resources/Airports/airports.tsv

Every airport with an IATA code and scheduled passenger service, one per line:

  IATA <tab> name <tab> city <tab> ISO country <tab> IANA time zone (empty when not known)

Sources, both public domain:

  - OurAirports' airports.csv ("All data is released to the Public Domain", ourairports.com/data):
    code, name, city, country, region and the scheduled-service flag.
    curl -sSfL -o airports.csv https://davidmegginson.github.io/ourairports-data/airports.csv
  - The IANA time zone database's zone.tab (public domain), as the system has it:
    /usr/share/zoneinfo/zone.tab

A country with one zone, or with several zones that keep the same clock from 2026 to 2030 (checked
here hour by hour with Python's zoneinfo), gives every airport in it that zone. For a country whose
zones differ, the zone comes from the airport's region (`REGION_ZONES`, written from tzdata's own
descriptions of each zone), and an airport in a region split between zones is named on its own
(`AIRPORT_ZONES`). An airport in a split region that is not named gets no zone: the app keeps a
flight from it with local times and no zone, and says so, rather than guess.

  python3 -I Scripts/generate-airport-table.py airports.csv [zone.tab]
"""

import csv
import sys
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo

OUTPUT = Path(__file__).resolve().parent.parent / "OpenGlasses/Sources/Resources/Airports/airports.tsv"
KINDS = {"large_airport", "medium_airport", "small_airport", "seaplane_base"}
KIND_RANK = {"large_airport": 0, "medium_airport": 1, "small_airport": 2, "seaplane_base": 3}

# Countries tzdata's zone.tab does not list.
COUNTRY_ZONES = {
    "XK": "Europe/Belgrade",
    # One official time for the whole country; airlines and airports keep Beijing time.
    "CN": "Asia/Shanghai",
}

def _regions(zone, codes):
    return {code: zone for code in codes.split()}

# Countries whose zones keep different clocks: region (OurAirports iso_region) -> zone, or None
# for a region split between zones, whose airports are named in AIRPORT_ZONES or get no zone.
REGION_ZONES = {
    **_regions("America/New_York", "US-CT US-DC US-DE US-GA US-MA US-MD US-ME US-NC US-NH US-NJ US-NY "
                                   "US-OH US-PA US-RI US-SC US-VA US-VT US-WV US-FL US-IN US-KY US-MI"),
    **_regions("America/Chicago", "US-AL US-AR US-IA US-IL US-KS US-LA US-MN US-MO US-MS US-OK US-WI "
                                  "US-TX US-ND US-SD US-NE US-TN"),
    **_regions("America/Denver", "US-CO US-MT US-NM US-UT US-WY"),
    **_regions("America/Boise", "US-ID"),
    **_regions("America/Phoenix", "US-AZ"),
    **_regions("America/Los_Angeles", "US-CA US-NV US-WA US-OR"),
    **_regions("America/Anchorage", "US-AK"),
    **_regions("Pacific/Honolulu", "US-HI"),

    **_regions("America/Edmonton", "CA-AB CA-NT"),
    **_regions("America/Vancouver", "CA-BC"),
    **_regions("America/Winnipeg", "CA-MB"),
    **_regions("America/Halifax", "CA-NS CA-PE"),
    **_regions("America/Moncton", "CA-NB"),
    **_regions("America/St_Johns", "CA-NL"),
    **_regions("America/Toronto", "CA-ON CA-QC"),
    **_regions("America/Regina", "CA-SK"),
    **_regions("America/Whitehorse", "CA-YT"),
    **_regions(None, "CA-NU"),

    **_regions("Australia/Sydney", "AU-NSW AU-ACT"),
    **_regions("Australia/Melbourne", "AU-VIC"),
    **_regions("Australia/Hobart", "AU-TAS"),
    **_regions("Australia/Brisbane", "AU-QLD"),
    **_regions("Australia/Adelaide", "AU-SA"),
    **_regions("Australia/Darwin", "AU-NT"),
    **_regions("Australia/Perth", "AU-WA"),

    **_regions("Europe/Kaliningrad", "RU-KGD"),
    **_regions("Europe/Moscow", "RU-ARK RU-CE RU-CU RU-DA RU-IN RU-IVA RU-KB RU-KDA RU-KIR RU-KL RU-KO "
                                "RU-KOS RU-KR RU-MO RU-MOS RU-MOW RU-MUR RU-NEN RU-NIZ RU-PNZ RU-PSK "
                                "RU-SE RU-SPE RU-STA RU-TA RU-VGG RU-VLG RU-VOR RU-YAR RU-BEL RU-BRY "
                                "RU-KC RU-KLU RU-KRS RU-LEN RU-LIP RU-NGR RU-ORL RU-ROS RU-RYA RU-SMO "
                                "RU-TAM RU-TUL RU-TVE RU-VLA RU-AD"),
    **_regions("Europe/Samara", "RU-SAM RU-UD"),
    **_regions("Europe/Astrakhan", "RU-AST"),
    **_regions("Europe/Saratov", "RU-SAR"),
    **_regions("Europe/Ulyanovsk", "RU-ULY"),
    **_regions("Asia/Yekaterinburg", "RU-BA RU-CHE RU-KGN RU-KHM RU-ORE RU-PER RU-SVE RU-TYU RU-YAN"),
    **_regions("Asia/Omsk", "RU-OMS"),
    **_regions("Asia/Novosibirsk", "RU-NVS"),
    **_regions("Asia/Barnaul", "RU-ALT RU-AL"),
    **_regions("Asia/Tomsk", "RU-TOM"),
    **_regions("Asia/Novokuznetsk", "RU-KEM"),
    **_regions("Asia/Krasnoyarsk", "RU-KK RU-KYA RU-TY"),
    **_regions("Asia/Irkutsk", "RU-IRK RU-BU"),
    **_regions("Asia/Chita", "RU-ZAB"),
    **_regions("Asia/Yakutsk", "RU-AMU RU-SA"),
    **_regions("Asia/Vladivostok", "RU-PRI RU-KHA RU-YEV"),
    **_regions("Asia/Magadan", "RU-MAG"),
    **_regions("Asia/Sakhalin", "RU-SAK"),
    **_regions("Asia/Kamchatka", "RU-KAM"),
    **_regions("Asia/Anadyr", "RU-CHU"),

    **_regions("America/Sao_Paulo", "BR-DF BR-ES BR-GO BR-MG BR-PR BR-RJ BR-RS BR-SC BR-SP"),
    **_regions("America/Bahia", "BR-BA"),
    **_regions("America/Fortaleza", "BR-CE BR-MA BR-PI BR-RN"),
    **_regions("America/Recife", "BR-PE BR-PB"),
    **_regions("America/Maceio", "BR-AL BR-SE"),
    **_regions("America/Belem", "BR-PA BR-AP"),
    **_regions("America/Araguaina", "BR-TO"),
    **_regions("America/Manaus", "BR-AM"),
    **_regions("America/Campo_Grande", "BR-MS"),
    **_regions("America/Cuiaba", "BR-MT"),
    **_regions("America/Porto_Velho", "BR-RO"),
    **_regions("America/Boa_Vista", "BR-RR"),
    **_regions("America/Rio_Branco", "BR-AC"),

    **_regions("Asia/Jakarta", "ID-AC ID-BB ID-BE ID-BT ID-JA ID-JB ID-JI ID-JK ID-JT ID-LA ID-KR ID-RI "
                               "ID-SB ID-SS ID-SU ID-YO"),
    **_regions("Asia/Pontianak", "ID-KB ID-KT"),
    **_regions("Asia/Makassar", "ID-BA ID-GO ID-KI ID-KS ID-KU ID-NB ID-NT ID-SA ID-SG ID-SN ID-SR ID-ST"),
    **_regions("Asia/Jayapura", "ID-MA ID-MU ID-PA ID-PB ID-PD ID-PP ID-PS ID-PT"),

    **_regions("America/Mexico_City", "MX-AGU MX-CAM MX-CHP MX-COL MX-DIF MX-CMX MX-DUR MX-GRO MX-GUA "
                                      "MX-HID MX-JAL MX-MEX MX-MIC MX-MOR MX-OAX MX-PUE MX-QUE MX-SLP "
                                      "MX-TAB MX-TLA MX-VER MX-ZAC MX-COA MX-TAM"),
    **_regions("America/Monterrey", "MX-NLE"),
    **_regions("America/Merida", "MX-YUC"),
    **_regions("America/Chihuahua", "MX-CHH"),
    **_regions("America/Cancun", "MX-ROO"),
    **_regions("America/Tijuana", "MX-BCN"),
    **_regions("America/Mazatlan", "MX-BCS MX-SIN MX-NAY"),
    **_regions("America/Hermosillo", "MX-SON"),

    **_regions("Atlantic/Canary", "ES-CN"),
    **_regions("Pacific/Bougainville", "PG-NSB"),
    **_regions("Atlantic/Azores", "PT-20"),
    **_regions("Atlantic/Madeira", "PT-30"),
    **_regions("Pacific/Galapagos", "EC-W"),
    **_regions("America/Coyhaique", "CL-AI"),
    **_regions("America/Punta_Arenas", "CL-MA"),
    **_regions("Asia/Hovd", "MN-071 MN-043 MN-046"),
    **_regions(None, "MN-065 MN-057"),
    **_regions("Pacific/Chuuk", "FM-TRK FM-YAP"),
    **_regions("Pacific/Pohnpei", "FM-PNI"),
    **_regions("Pacific/Kosrae", "FM-KSA"),
    **_regions("Pacific/Tarawa", "KI-G"),
    **_regions("Pacific/Kanton", "KI-P"),
    **_regions("Pacific/Kiritimati", "KI-L"),
    **_regions("Pacific/Wake", "UM-79"),
    **_regions("Africa/Kinshasa", "CD-KN CD-BC CD-KG CD-KL CD-MN CD-EQ CD-MO CD-NU CD-SU"),
    **_regions(None, "CD-TU"),
}

# The default zone of a country whose zones differ, for a region not in REGION_ZONES.
COUNTRY_DEFAULTS = {
    "ES": "Europe/Madrid", "PG": "Pacific/Port_Moresby", "PT": "Europe/Lisbon", "EC": "America/Guayaquil",
    "CL": "America/Santiago", "MN": "Asia/Ulaanbaatar", "CD": "Africa/Lubumbashi", "NZ": "Pacific/Auckland",
    "GL": "America/Nuuk", "PF": "Pacific/Tahiti", "UM": "Pacific/Midway",
}

def _airports(zone, codes):
    return {code: zone for code in codes.split()}

# Airports in a split region, each named; None means it is not known closely enough to give a zone.
AIRPORT_ZONES = {
    # Florida's panhandle west of the Apalachicola keeps Central time.
    **_airports("America/Chicago", "PNS VPS DSI ECP"),
    # Texas: El Paso keeps Mountain time.
    **_airports("America/Denver", "ELP"),
    # Western Kentucky, middle and west Tennessee, Indiana's north-west and south-west corners and
    # Michigan's Upper Peninsula counties on the Wisconsin line keep Central time.
    **_airports("America/Chicago", "OWB PAH BNA MEM MKL EVV GYY MGC IMT IWD"),
    **_airports("America/New_York", "CHA TRI TYS"),
    # The Dakotas' and Nebraska's south-west and west keep Mountain time; Idaho's north Pacific.
    **_airports("America/Denver", "DIK RAP AIA BFF CDR"),
    **_airports("America/Los_Angeles", "LWS"),
    # Alaska's western Aleutians.
    **_airports("America/Adak", "ADK AKB"),

    # British Columbia: the north-east keeps Mountain Standard all year; the East Kootenay, Mountain.
    **_airports("America/Dawson_Creek", "YXJ"),
    **_airports("America/Fort_Nelson", "YYE"),
    **_airports("America/Edmonton", "YXC"),
    # North-western Ontario keeps Central time; the far-north communities between are not placed.
    **_airports("America/Winnipeg", "YAG YQK YRL YXL YHP YNO KEW YAC YPM YVZ ZSJ MSA ZPB ZRJ XBE YTL"),
    **_airports(None, "KIF YAX WNN SUR XKS YER YWP YFH YLH YPL YOG YPO"),
    # Quebec: the Magdalen Islands keep Atlantic time; the Lower North Shore east of 63° W, Atlantic
    # Standard all year.
    **_airports("America/Halifax", "YGR"),
    **_airports("America/Blanc-Sablon", "YBX ZTB ZGS ZLT YHR YIF"),
    # Labrador keeps Atlantic time, apart from its south-east coast, on Newfoundland time.
    **_airports("America/Goose_Bay", "YYR YWK ZUM YDP YHO YMN YRG YSO YNP"),
    **_airports("America/St_Johns", "YWM YFX YHA YMH YHG"),
    **_airports(None, "YBI YRF"),
    # Nunavut: Qikiqtaaluk on Eastern time, Kivalliq on Central, Kitikmeot on Mountain; Coral
    # Harbour on Eastern Standard all year.
    **_airports("America/Iqaluit", "YFB YAB YCY YGT YGZ YIO YLC YTE YUX YVM YXP YSK"),
    **_airports("America/Rankin_Inlet", "YRT YBK YCS YEK YXN YUT"),
    **_airports("America/Resolute", "YRB"),
    **_airports("America/Atikokan", "YZS"),
    **_airports("America/Cambridge_Bay", "YCB YCO YHK"),
    **_airports(None, "YYH YBB"),

    # New South Wales: Broken Hill keeps South Australia's time; Lord Howe Island its own.
    **_airports("Australia/Broken_Hill", "BHQ"),
    **_airports("Australia/Lord_Howe", "LDH"),

    # Sakha: Oymyakonsky, Ust-Yansky and Verkhoyansky districts one hour ahead of Yakutsk; the
    # eastern districts two.
    **_airports("Asia/Ust-Nera", "USR UKG DPT BQJ"),
    **_airports("Asia/Srednekolymsk", "SEK CKH CYX ZKP MQJ"),
    **_airports(None, "SUK"),

    # Brazil: Fernando de Noronha; south-western Amazonas on Acre's time.
    **_airports("America/Noronha", "FEN"),
    **_airports("America/Eirunepe", "ERN"),
    **_airports(None, "TBT"),

    # Mexico's northern border strip keeps the United States' daylight saving.
    **_airports("America/Ciudad_Juarez", "CJS"),
    **_airports("America/Matamoros", "MAM NLD REX PDS"),
    **_airports("America/Ojinaga", "OJI"),

    # Chile: Easter Island. New Zealand: the Chatham Islands. Greenland: Pituffik.
    **_airports("Pacific/Easter", "IPC"),
    **_airports("Pacific/Chatham", "CHT"),
    **_airports("America/Thule", "THU"),

    # French Polynesia: the Marquesas and the Gambier Islands.
    **_airports("Pacific/Marquesas", "NHV AUQ UAP UAH"),
    **_airports("Pacific/Gambier", "GMR"),
}


def zone_tab(path):
    zones = defaultdict(list)
    for line in open(path, encoding="utf-8"):
        if line.startswith("#") or not line.strip():
            continue
        country, _, zone = line.rstrip("\n").split("\t")[:3]
        zones[country].append(zone)
    return zones


START = datetime(2026, 1, 1, tzinfo=timezone.utc)
HOURS = [START + timedelta(hours=hour) for hour in range(24 * 365 * 5)]


def clock(zone):
    """The zone's offset at every hour from 2026 to 2030: two zones with the same clock are the same here."""
    info = ZoneInfo(zone)
    return tuple(int(moment.astimezone(info).utcoffset().total_seconds()) for moment in HOURS)


def clean(text):
    return " ".join(text.replace("\t", " ").split())


def main():
    airports_csv = sys.argv[1]
    zone_path = sys.argv[2] if len(sys.argv) > 2 else "/usr/share/zoneinfo/zone.tab"
    by_country = zone_tab(zone_path)
    clocks = {}
    one_clock = {}
    for country, zones in by_country.items():
        distinct = {clocks.setdefault(zone, clock(zone)) for zone in zones}
        if len(distinct) == 1:
            one_clock[country] = zones[0]

    rows = [row for row in csv.DictReader(open(airports_csv, encoding="utf-8"))
            if row["scheduled_service"] == "yes" and row["type"] in KINDS
            and len(row["iata_code"]) == 3 and row["iata_code"].isalpha() and row["iata_code"].isupper()]
    rows.sort(key=lambda row: (row["iata_code"], KIND_RANK[row["type"]]))

    lines, seen, unplaced = [], set(), []
    for row in rows:
        code, country, region = row["iata_code"], row["iso_country"], row["iso_region"]
        if code in seen:
            continue
        seen.add(code)
        if code in AIRPORT_ZONES:
            zone = AIRPORT_ZONES[code]
        elif country in COUNTRY_ZONES:
            zone = COUNTRY_ZONES[country]
        elif country in one_clock:
            zone = one_clock[country]
        elif region in REGION_ZONES:
            zone = REGION_ZONES[region]
        elif country in COUNTRY_DEFAULTS:
            zone = COUNTRY_DEFAULTS[country]
        else:
            sys.exit(f"{code}: {region} has no zone rule; add one to REGION_ZONES")
        if zone is not None:
            ZoneInfo(zone)  # A zone the system does not know stops the run.
            if country in by_country and country not in COUNTRY_ZONES and zone not in by_country[country]:
                sys.exit(f"{code}: {zone} is not one of {country}'s zones")
        else:
            unplaced.append(code)
        lines.append("\t".join([code, clean(row["name"]), clean(row["municipality"]), country, zone or ""]))

    for code in AIRPORT_ZONES:
        if code not in seen:
            print(f"note: {code} is named but has no scheduled service in this data", file=sys.stderr)

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    header = [
        "# Airports with scheduled passenger service: IATA, name, city, country, IANA time zone.",
        "# Generated by Scripts/generate-airport-table.py from public-domain data. Do not edit by hand.",
        "# An empty zone means the airport's zone is not known closely enough to give one.",
    ]
    OUTPUT.write_text("\n".join(header + lines) + "\n", encoding="utf-8")
    print(f"{len(lines)} airports, {len(unplaced)} without a zone: {' '.join(unplaced)}", file=sys.stderr)


if __name__ == "__main__":
    main()
