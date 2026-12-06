# Vérifier le transport HTTPS / Check managed HTTPS

[Guide français](../../../docs/SCRIPT_HTTPS_TUTORIAL_FR.md) ·
[English guide](../../../docs/SCRIPT_HTTPS_TUTORIAL.md)

| Langage / Language | Paquet / Package | Commande / Command |
| --- | --- | --- |
| Tcl | [http-probe-tcl-v3](http-probe-tcl-v3/) | `httpcheck_tcl` |
| Python | [http-probe-python-v3](http-probe-python-v3/) | `httpcheck_python` |

Les deux paquets lisent le même petit fichier public sur GitHub via le
service HTTPS de Mediabot. Ils démarrent désactivés et demandent
`http.fetch` et `irc.reply`. Les commandes ont des noms distincts et
peuvent cohabiter sur un canal de dev.

Both packages read the same small public GitHub file through Mediabot's
HTTPS service. They start disabled and request `http.fetch` and
`irc.reply`. Both commands can be enabled on one development channel.

```bash
for language in tcl python; do
  perl tools/plugin_v3_workshop.pl --test "http-probe-$language-v3" \
    --directory plugins/examples-v3/http-check --grant http.fetch --grant irc.reply || break
done
```
