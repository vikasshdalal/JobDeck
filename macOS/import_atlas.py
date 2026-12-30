"""Index local City Blocks CSV files for the optional offline globe."""
import csv
import ipaddress
import os
import sqlite3
import sys
import tempfile
from pathlib import Path


def build_index(files, target):
    target.parent.mkdir(exist_ok=True, parents=True, mode=0o700)
    with tempfile.NamedTemporaryFile(dir=target.parent, delete=False) as stream:
        temp = Path(stream.name)
    try:
        db = sqlite3.connect(temp)
        try:
            db.execute(
                "CREATE TABLE regions (network BLOB, bits INTEGER, lat INTEGER,"
                " lon INTEGER, PRIMARY KEY(network,bits)) WITHOUT ROWID"
            )
            for source in files:
                with open(source, encoding="utf-8-sig", newline="") as handle:
                    for row in csv.DictReader(handle):
                        if not row["latitude"] or not row["longitude"]:
                            continue
                        net = ipaddress.ip_network(row["network"])
                        lat, lon = float(row["latitude"]), float(row["longitude"])
                        if not (-90 <= lat <= 90 and -180 <= lon <= 180):
                            raise ValueError("Invalid coordinates")
                        db.execute(
                            "INSERT OR REPLACE INTO regions VALUES(?,?,?,?)",
                            (net.network_address.packed, net.prefixlen,
                             round(lat / 5) * 5, round(lon / 5) * 5),
                        )
            if not db.total_changes:
                raise ValueError("No network coordinates found")
            db.commit()
        finally:
            db.close()
        os.replace(temp, target)
    finally:
        temp.unlink(missing_ok=True)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("Usage: python3 macOS/import_atlas.py BLOCKS.csv [MORE.csv ...]")
    build_index(sys.argv[1:], Path.home() / ".local/share/mac-job-dashboard/regions.sqlite")
    print("Offline region index ready. Capture a new snapshot in Network.")
