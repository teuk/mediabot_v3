#!/usr/bin/env python3
"""Build the bundled ISS lookup from three extracted Natural Earth layers."""

import argparse
import json
from pathlib import Path

import shapefile
from shapely import make_valid
from shapely.geometry import shape


CONTINENTS = {
    "Africa": ("Afrique", "Africa"),
    "Antarctica": ("Antarctique", "Antarctica"),
    "Asia": ("Asie", "Asia"),
    "Europe": ("Europe", "Europe"),
    "North America": ("Amérique du Nord", "North America"),
    "Oceania": ("Océanie", "Oceania"),
    "South America": ("Amérique du Sud", "South America"),
}
MULTICONTINENT = {
    "Russia": ("Europe/Asie", "Europe/Asia"),
    "Turkey": ("Europe/Asie", "Europe/Asia"),
    "Kazakhstan": ("Europe/Asie", "Europe/Asia"),
    "Egypt": ("Afrique/Asie", "Africa/Asia"),
}
OCEANS = {
    "Arctic Ocean": ("océan Arctique", "Arctic Ocean"),
    "SOUTHERN OCEAN": ("océan Austral", "Southern Ocean"),
    "North Atlantic Ocean": ("Atlantique Nord", "North Atlantic"),
    "South Atlantic Ocean": ("Atlantique Sud", "South Atlantic"),
    "North Pacific Ocean": ("Pacifique Nord", "North Pacific"),
    "South Pacific Ocean": ("Pacifique Sud", "South Pacific"),
    "INDIAN OCEAN": ("océan Indien", "Indian Ocean"),
}


def polygons(geometry):
    if geometry.geom_type == "Polygon":
        yield geometry
    elif geometry.geom_type in {"MultiPolygon", "GeometryCollection"}:
        for part in geometry.geoms:
            yield from polygons(part)


def encode_polygons(geometry):
    def ring(line):
        return [[round(x, 4), round(y, 4)] for x, y in list(line.coords)[:-1]]

    result = []
    for polygon in polygons(geometry.simplify(0.01, preserve_topology=True)):
        exterior = ring(polygon.exterior)
        xs, ys = zip(*exterior)
        bounds = [min(xs), min(ys), max(xs), max(ys)]
        result.append([bounds, exterior, *(ring(hole) for hole in polygon.interiors)])
    return result


def geography(record):
    return make_valid(shape(record.shape.__geo_interface__))


def build_land(path):
    regions = list(shapefile.Reader(str(path)).iterShapeRecords())

    def names(row):
        return row.NAME_FR or row.GEOUNIT, row.NAME_EN or row.GEOUNIT

    sovereign_names = {
        row.record.SOVEREIGNT: names(row.record)
        for row in regions
        if row.record.GEOUNIT == row.record.SOVEREIGNT
    }
    sovereign_names["United Kingdom"] = ("Royaume-Uni", "United Kingdom")
    result = []
    for region in regions:
        row = region.record
        local = names(row)
        sovereign = sovereign_names.get(row.SOVEREIGNT)
        if sovereign and row.SOVEREIGNT != row.GEOUNIT:
            local = tuple(f"{name} ({country})" for name, country in zip(local, sovereign))
        continent = MULTICONTINENT.get(row.GEOUNIT) or CONTINENTS.get(
            row.CONTINENT, CONTINENTS.get(row.REGION_UN, ("", ""))
        )
        labels = [", ".join(filter(None, parts)) for parts in zip(local, continent)]
        rings = encode_polygons(geography(region))
        if rings:
            result.append([*labels, rings])
    return result


def build_marine(path):
    entries = []
    for region in shapefile.Reader(str(path)).iterShapeRecords():
        row = region.record
        if row.featurecla not in {"ocean", "sea", "gulf"} or not row.name:
            continue
        labels = OCEANS.get(row.name, (row.name_fr or row.name, row.name_en or row.name))
        geometry = geography(region)
        rings = encode_polygons(geometry)
        if rings:
            entries.append((geometry.area, [*labels, rings]))
    return [row for _, row in sorted(entries, key=lambda entry: entry[0])]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("map_units", type=Path)
    parser.add_argument("marine", type=Path)
    parser.add_argument("ocean", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    land = build_land(args.map_units)
    marine = build_marine(args.marine)
    water = [
        poly
        for entry in shapefile.Reader(str(args.ocean)).iterShapeRecords()
        for poly in encode_polygons(geography(entry))
    ]
    with args.output.open("w", encoding="utf-8", newline="\n") as stream:
        stream.write("{\n")
        for index, (key, rows) in enumerate((("land", land), ("marine", marine), ("ocean", water))):
            if index:
                stream.write(",\n")
            stream.write(f'  "{key}": [\n')
            stream.write(",\n".join(
                "    " + json.dumps(row, ensure_ascii=False, separators=(",", ":")) for row in rows
            ))
            stream.write("\n  ]")
        stream.write("\n}\n")


if __name__ == "__main__":
    main()
