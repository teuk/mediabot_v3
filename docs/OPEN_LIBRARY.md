# Recherche de livres sur IRC

Dans un canal, utilise `!livre <titre>` ou `!book <title>`. Le bot affiche un
résultat du catalogue Open Library avec le titre, les auteurs disponibles,
l’année de première publication, la pagination médiane des éditions
renseignées, le nombre d’éditions cataloguées et le lien vers l’œuvre.
Les champs manquants sont omis.
Le nom de la commande choisit la langue de la recherche et des messages.

```irc
!livre Le Petit Prince
!livre détails Le Petit Prince
!book details The Hobbit
!help livre
```

Le mode `détails` (ou `details`) ajoute un court extrait du résumé et jusqu’à
trois sujets lorsqu’ils figurent sur la fiche. Le catalogue fournit les
textes dans leur langue d’origine. La fiche de base reste visible si la
lecture des détails échoue.

[Open Library](https://openlibrary.org/) fournit les métadonnées du catalogue.
La recherche utilise son [API publique](https://openlibrary.org/dev/docs/api/search)
sans clé. Les résultats positifs sont gardés en mémoire quinze minutes, les
recherches vides deux minutes. Mediabot limite les nouvelles recherches à une par minute et par instance, dans un
processus séparé de la boucle IRC. Le mode détaillé peut faire un second appel
espacé pour lire la fiche. Les résultats en cache sont disponibles immédiatement.

Les administrateurs qui utilisent régulièrement cette commande peuvent
identifier leur instance selon les [règles d’accès Open Library](https://openlibrary.org/developers/api).
Dans la configuration Mediabot, ajoute une section `[openlibrary]` avec
`CONTACT_EMAIL` réglé sur une adresse où l’équipe Open Library peut te joindre.
Une fois cette adresse configurée, l’intervalle minimal passe à dix secondes.
L’adresse figure dans l’en-tête HTTP envoyé à Open Library.

[À propos des données du catalogue et de CC0](https://openlibrary.org/help/faq/using)
