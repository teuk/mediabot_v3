# The International Space Station on IRC

Use `!iss` in a public channel to get the station’s reported position, the
region below it, altitude, speed and an OpenStreetMap marker. The UTC time belongs to the observation.
When available, sunlight information describes the station’s illumination.

```irc
!iss
!help iss
```

La commande `!iss` indique la zone survolée, les coordonnées, l’altitude et la
vitesse de la Station spatiale internationale. Sur les terres, elle affiche le
pays ou territoire et le continent. En mer, elle affiche le bassin ou la mer
quand la carte fournit un nom. Le lien ouvre la carte à la position de l’ISS au
moment indiqué en UTC. La réponse suit la langue française ou anglaise du
canal. L’éclairage de la station ne suffit pas à prévoir sa visibilité depuis
le sol.

Mediabot uses the public [Where The ISS At API](https://wheretheiss.at/w/developer)
and links the resulting coordinates to [OpenStreetMap](https://www.openstreetmap.org/).
It allows one request every ten seconds per instance and discards observations
older than one minute. The service currently requires no API key. The command
uses the existing database schema and runs its HTTP request off the IRC loop.

## Cartographic data

The lookup uses public-domain [Natural Earth vectors](https://www.naturalearthdata.com/about/terms-of-use/).
The country and territory labels come from the 1:50m map units, with geographic
continent names. Several transcontinental countries carry both continent
names. Offshore labels come from the 1:10m named marine areas, checked against
the 1:50m ocean mask. The same coordinates drive the label and the map marker.
The lookup uses generalized coastlines and boundaries. Where it cannot assign
a region, the response still shows the coordinates.

The bundled lookup was made from these Natural Earth archives.

| Layer | Version | SHA-256 |
| --- | --- | --- |
| [50m admin-0 map units](https://naturalearth.s3.amazonaws.com/50m_cultural/ne_50m_admin_0_map_units.zip) | 5.1.1 | `f449ec126985e5aab30aea4b439c2d9eb0c5d40bd722fc1036ad3b6477e25cdd` |
| [10m named marine areas](https://naturalearth.s3.amazonaws.com/10m_physical/ne_10m_geography_marine_polys.zip) | 5.1.0 | `a2d3395904c41e718e02c3ec5bc988712164c524c236fad32d95d282ca303b2a` |
| [50m ocean mask](https://naturalearth.s3.amazonaws.com/50m_physical/ne_50m_ocean.zip) | 4.1.0 | `abf268ba229f5eaab5012d7bfba340b424a4d25ed1efa085815c4a17ee0fd77d` |

To regenerate the lookup, extract the archives and run this command with
PyShp 3.1.10 and Shapely 2.2.0. Mediabot loads the generated file in the ISS
worker with its existing Perl JSON parser.

```sh
python3 tools/build_iss_geography.py \
  ne_50m_admin_0_map_units.shp \
  ne_10m_geography_marine_polys.shp \
  ne_50m_ocean.shp \
  Mediabot/External/data/iss_geography.json
```
