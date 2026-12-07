# Mediabot 3.9 · plan de qualification

Le dernier stable publié est [3.7](https://github.com/teuk/mediabot_v3/releases/tag/3.7).
Le point de départ de cette revue est le snapshot MB1518, commit
`795730af5ed8492cfe310fa1769257e6b2b8c3f4`, `VERSION=3.8dev-20261207_122354`.
Ce commit sert de référence pour comparer et préparer le candidat de release.

## État de départ

| Contrôle | Preuve disponible |
| --- | --- |
| CI hors ligne et installation Debian 13 | Les deux workflows ont réussi sur MB1518. [CI](https://github.com/teuk/mediabot_v3/actions/runs/47819681836) · [Debian 13](https://github.com/teuk/mediabot_v3/actions/runs/47819681885) |
| Archives | La répétition 3.9 de MB1518 produit les six mêmes fichiers octet pour octet lors de deux constructions. |
| Qualification MB1519 | Les tests locaux sur `teuk`, la CI et le job Debian ont réussi sur `5bd5f0dd`. L’étape 3.7 → 3.9 a été exécutée dans le job Debian. [CI](https://github.com/teuk/mediabot_v3/actions/runs/47824880282) · [Étape Debian](https://github.com/teuk/mediabot_v3/actions/runs/47824880355/job/146648489254#step:14:1) |
| Base de données | La CI de MB1518 part de la 3.3 pour l’upgrade historique. Par rapport au tag 3.7, il existe une seule nouvelle migration SQL, `20261128_rss_exclusions.sql`. |
| Publication | MB1521 ajoute le workflow du tag annoté `3.9`, les notes EN/FR et les tests hors ligne du publieur. Les deux CI et les archives du commit final restent à vérifier avant le tag. |

## Travaux avant la décision de sortie

Traiter les portes P0 avant la sortie. Si une recette détecte un défaut,
le corriger dans un lot ciblé et rejouer le contrôle sur le candidat qui
contient la correction. Les parcours existants restent la référence
pour arbitrer les changements de comportement.

| Priorité et domaine | Contrôle à réaliser sur le candidat | Preuve attendue |
| --- | --- | --- |
| **P0 · Migration 3.7 → 3.9** | Construire le candidat depuis son commit. Importer le vrai schéma de la 3.7 avec un canal, un abonnement RSS et deux articles déjà connus. Appliquer les migrations dans l’ordre documenté. | L’abonnement, son état de poll et les articles déjà annoncés ou en attente sont conservés. Une installation neuve et une base migrée convergent vers le schéma attendu. Sauvegarde logique restaurée et réapplication déterministe. MB1519 ajoute cette porte à la CI Debian. |
| **P0 · Mise à jour du bot et restauration** | Sur une instance de recette isolée issue de 3.7, utiliser le chemin de mise à jour documenté. Relever VERSION, configuration, identité de service, politiques, scores et rappels avant et après. Revenir à la version et à la sauvegarde correspondantes, puis réappliquer. | Le bot démarre sur le SHA voulu et rejoint le salon. La restauration rend 3.7 utilisable avec ses données. Préciser le canal de mise à jour et les étapes distinctes de restauration du code et de la base. |
| **P0 · Noyau IRC et accès** | Recette dev sur une connexion directe et avec ZNC si un environnement de recette le permet. Exercer redémarrage, reconnexion, JOIN, préfixe, commande privée/publique, identification Owner en Partyline, révocation de droits et réponse qui se termine après une reconnexion. | Les commandes reprennent après reconnexion avec les droits et la destination corrects. Aucune réponse différée n’est livrée sur la nouvelle connexion. Consigner les parcours indisponibles séparément. |
| **P0 · Publication** | Finaliser les notes 3.9, le changelog daté, l’inventaire et les informations de mise à jour. Exécuter les contrôles de [publication 3.9](RELEASING.md#github-publication-for-39) sur le commit final. | Sur le même commit final, CI et Debian vertes, deux archives et leurs quatre fichiers d’accompagnement vérifiés. Publication déclenchée uniquement après décision explicite et vérification du tag annoté et du commit. |
| **P1 · RSS en fonctionnement** | Vérifier un flux existant sur une base 3.7 avant migration, puis sur la base migrée. Rejouer un article déjà traité, un article admissible et une exclusion par canal. | Le flux existant reste utilisable avant migration. Ensuite, aucune ancienne annonce ne repart, un article non exclu passe et l’exclusion agit seulement sur le canal choisi. |
| **P1 · MetaAI et fournisseurs externes** | Sur un salon de recette, essayer une plaisanterie sur un nick présent, une question qui requiert des sources et une source vidéo YouTube. Tester `prévisions` avec accents, les alias météo, `iss` et la recherche Open Library. Simuler une panne HTTP dans les fixtures. | La conversation reste dans le contexte du canal. Les sources et la preview correspondent à la réponse. Les API donnent une réponse lisible en français et en anglais, avec un délai borné et un message exploitable en cas d’échec. |
| **P1 · Radio, jeux et données communautaires** | Avec les fonctionnalités déjà activées en recette, lire le titre radio et exercer une lecture, les previews vidéo, Trivia et un rappel. Faire une courte observation après reconnexion. | Pas de lecture doublée, d’annonce doublée ni de perte de score ou de rappel. Relever les erreurs répétées et l’évolution des ressources sur une période consignée. |
| **P1 · mbweb** | Utiliser un salon de recette avec les comptes existants, un compte autorisé, un compte sans droit et une requête anonyme. Vérifier l’état d’une publication absente et d’une publication périmée. | Accès accordés ou refusés selon les droits et indication claire de la fraîcheur. La CI Node donne la preuve hors ligne, l’essai sur l’instance prouve la configuration réelle. |
| **P1 · Plugins** | Rejouer un exemple en Perl, Python et Tcl. Sur le dev, charger un paquet désactivé puis vérifier `observe`, `on` sur un seul salon et le déchargement. Exercer un plugin HTTPS avec fixture. | Exécution, périmètre et effets conformes, avec le résultat de `.plugins doctor` et un test de déchargement. |

### Sélection du candidat par l’updater

MB1520 ajoute le [parcours de mise à jour par tag stable](RELEASING.md#update-an-existing-git-installation-to-an-approved-stable-release).
Le précontrôle affiche le SHA du tag annoté et la bascule exige ce même SHA.
Le test hors ligne utilise un vrai dépôt Git, vérifie la conservation de
l’état privé et provoque un échec d’activation pour vérifier la restauration
de l’arbre. La recette de l’instance inclut toujours le redémarrage, la
reconnexion et la restauration SQL séparée. Les installations plus anciennes
utilisent le chemin manuel pour adopter le nouvel updater.

## Ordre de travail

1. Conserver la preuve de migration MB1519 et intégrer le parcours stable MB1520.
   Préparer les notes de version par domaine et relever les dépréciations,
   les dépendances et les actions opérateur nécessaires.
2. Figer un candidat de recette et exécuter la mise à jour/restauration, les
   parcours IRC et les vérifications de fonctionnalités ci-dessus. Choisir les
   environnements de recette disponibles avec l’opérateur.
3. Préparer l’identité finale et tester le chemin de publication. Rejouer les
   portes P0 sur le commit final, comparer les résultats et décider de la sortie.

Pour chaque preuve, conserver la date, le SHA, `VERSION`, l’environnement,
le résultat attendu et observé et la référence au journal pertinent. Inscrire
`à faire` ou `indisponible` quand un contrôle n’a pas été exécuté. La procédure
historique et les commandes de packaging sont dans [Releasing Mediabot](RELEASING.md).
