# Évals des skills

Chaque cas envoie un message à Claude avec le plugin `atelier` chargé, puis vérifie ce qu'il a fait.
Un skill couvert a au moins un cas de chaque sorte : il se déclenche, il se tait, il respecte sa règle.

| Skill | Se déclenche | Se tait | Règle vérifiée |
|---|---|---|---|
| `cadrer-un-projet` | une app dont rien n'est écrit | une question sur du code existant | une étape à la fois, le hors périmètre demandé, aucun fichier écrit |
| `avant-d-automatiser` | « je veux un bot qui… » | réparer un cron existant | nomme le goulot et le suivant, une automatisation au plus |
| `systematic-debugging` | « ça plante », avec un script cassé | ajouter une fonction simple | voit l'erreur avant de modifier le script, corrige la cause |

## Lancer

Depuis la racine du dépôt :

```bash
claude plugin eval . --scaffold --ablation none -j 4 --allow-tools Edit Write Bash --no-publish
claude plugin eval . --ablation none --runs 1 --case 'cadrer-un-projet-*' --allow-tools Edit Write --no-publish   # un seul skill
```

- La suite complète ouvre 27 sessions (9 cas, 3 essais), prises sur le quota du compte. Elle se lance à la main, après une
  modification d'un skill couvert ou de sa `description`. La CI ne la lance pas.
- `--ablation none` est nécessaire : sans lui, le critère « le skill s'est déclenché » sort du score des cas qui en
  ont d'autres, ceux de la règle. Un skill muet peut alors y avoir 100 %. Il divise aussi les sessions par deux.
- Les cas `systematic-debugging` demandent toujours `--scaffold` et `Bash`. `--scaffold` exécute leur `fixture.sh` sur
  le poste, pour poser le script cassé.
- ⚠️ `Bash` n'est accordé que dans un bac à sable : intégré à macOS, fourni par `bubblewrap` et `socat` sous Linux,
  absent de Windows hors WSL. Là, lancer les autres skills un par un, sans `Bash`.
- Une éval tourne dans un dossier vide, sans `CLAUDE.md` ni réglages personnels.

## Ajouter un cas

Un dossier `<skill>-<ce qui est vérifié>/`, avec `prompt.md` et un fichier par critère dans `graders/`. Avant de le garder,
le voir tomber :

- **« se tait »** : dans une copie du dépôt, élargir la `description` du skill. Le cas doit passer au rouge ; une
  question trop simple reste verte quoi qu'on écrive.
- **« règle »** : lancer avec `--ablation with-without`. Un critère aussi vert sans le plugin protège d'une
  régression, mais ne montre pas l'apport du skill. Aujourd'hui, seuls `demande-le-hors-perimetre` et
  `nomme-le-prochain-goulot` le montrent.
