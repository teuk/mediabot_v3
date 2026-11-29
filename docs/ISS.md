# The International Space Station on IRC

Use `!iss` in a public channel to get the station’s reported position, altitude,
speed and an OpenStreetMap marker. The UTC time belongs to the observation.
When available, sunlight information describes the station’s illumination.

```irc
!iss
!help iss
```

La commande `!iss` indique la position, l’altitude et la vitesse de la Station
spatiale internationale. Le lien ouvre la carte à la position de l’ISS au
moment indiqué en UTC. La réponse suit la langue française ou anglaise du
canal. L’éclairage de la station ne suffit pas à prévoir sa visibilité depuis
le sol.

Mediabot uses the public [Where The ISS At API](https://wheretheiss.at/w/developer)
and links the resulting coordinates to [OpenStreetMap](https://www.openstreetmap.org/).
It allows one request every ten seconds per instance and discards observations
older than one minute. The service currently requires no API key. The command
uses the existing database schema and runs its HTTP request off the IRC loop.
