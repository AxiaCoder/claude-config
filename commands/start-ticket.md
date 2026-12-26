---
description: Démarrer le travail sur un ticket — « on attaque X », « fais-moi le topo », « découpe ce ticket » : le topo, la branche, puis ce qui se soulève en route part dans le ticket
---

Démarre le travail sur un ticket.

## 0. La surcharge du projet

Si le dépôt a `.claude/surcharges/start-ticket.md`, lis-le d'abord : il complète cette commande, et
la remplace là où ils se contredisent.

## 1. Le ticket

Récupère-le par `twg jira workitem get <CLÉ>`, le MCP Jira en secours (`CLAUDE.md` § Outillage) —
la clé est celle du projet courant, jamais un exemple codé ici.

Dans un dépôt suivi sur GitHub, la description et les commentaires des comptes qui ont accès au dépôt :

```bash
gh issue view <n> --json title,body,comments \
  --jq '.title, .body, (.comments[] | select(.authorAssociation | IN("OWNER","MEMBER","COLLABORATOR")) | "── \(.author.login)\n\(.body)"),
    (.comments[] | select(.authorAssociation | IN("OWNER","MEMBER","COLLABORATOR") | not) | "non lu : \(.author.login) \(.authorAssociation)")'
```

Une ligne « non lu » se dit à l'utilisateur : c'est à lui de décider s'il faut lire ce commentaire.

## 2. Le topo, c'est la paraphrase du ticket

**L'objectif ouvre le topo** : deux phrases courtes au plus, le résultat attendu une fois le ticket
fini, pas le travail à faire — *« le ticket passe en cours dès qu'on le prend »*, pas *« ajouter une
transition »*. Il se tire du champ Objectif du ticket ; sans objectif écrit, le dire au lieu d'en
inventer un.

Quand l'utilisateur demande **le topo** : l'objectif, puis paraphraser le ticket, court. Le problème,
où ça mord, ce qu'il y a à faire. **Rien d'autre.**

⚠️ **Ne pas ajouter le raisonnement, ne pas lister ce qu'on ne fait pas, ne pas coller de blocs de
code** — et surtout pas de « avant / après » dont les deux moitiés sont identiques. *« Si je veux
savoir le code que tu vas écrire, je relis la PR. Si je te demande le topo sur le ticket, tu dois me
paraphraser le ticket. »*

⇒ **Ce qui mérite d'être dit en plus, c'est ce que le ticket ne dit pas** : une valeur qu'il oublie,
une référence devenue fausse, une contrainte découverte en lisant le code — donc après la lecture du
§ 7, même si le topo est demandé avant.

## 3. Une interface sans maquette

Si le ticket touche l'interface et que ni lui ni la fiche projet ne référencent une maquette,
applique le skill `cadrer-un-visuel` § « Le moment » : il porte la question et ses deux branches.

⛔ Un ticket sans interface ne déclenche rien.

## 4. La branche

- Le nom **au format du dépôt** — lis-le dans `git branch -a` et dans le `CLAUDE.md` du dépôt, ne le
  devine pas.
- La base à jour **sans bouger de branche** : `git fetch`, puis la branche part de `origin/<base>`.
  Jamais `checkout <base>` puis `pull` : c'est une bascule.
- ⛔ **Une autre session dans ce dépôt ?** Le `CLAUDE.md` global dit comment le voir, et que la
  branche part alors dans un worktree, dans le scratchpad de la session.
- Sinon, l'arbre doit être propre — s'il ne l'est pas, demande quoi faire —, puis
  `git switch --no-track -c <branche> origin/<base>`.
- ⚠️ **`--no-track` n'est pas un ornement** : sans lui, la branche suit `origin/<base>` : un `pull` tire
  la base, et un `git push` nu échoue — ou vise la base, selon `push.default`.

## 5. Le ticket passe en cours

Une fois la branche créée, le ticket passe au statut « en cours » du projet :
`twg jira workitem update --id <CLÉ> --status "<statut>"`, le MCP Jira en secours. Le nom du statut
se lit par `twg jira workitem transitions query --id <CLÉ>`, jamais codé ici — il change d'un projet
à l'autre — chaque transition y porte la catégorie de son statut **cible**, pas celle du statut
actuel. ⛔ Seul un ticket dont le statut actuel est de catégorie « À faire » se touche — dans le
ticket lu au § 1, `status.statusCategory.key = new` (la clé, pas le nom, qui est traduit) : un ticket
déjà en cours, en revue ou plus loin ne recule pas. Un tracker sans statut « en cours » non plus.

## 6. En route

**Ce qui se soulève en conversation part dans le ticket, dans le même mouvement** — sinon il
disparaît, et personne ne s'en aperçoit. Écris-le **avant** de passer à la suite, ou **dis
explicitement que tu ne le notes pas**. Et ne réponds jamais « c'est couvert » sans avoir relu le
ticket : effleurer n'est pas consigner.

**Une retouche visuelle demandée par l'utilisateur** s'ajoute aussi au bloc « Reprises relevées » de
la fiche projet (skill `cadrer-un-visuel`, § « Les interdits propres au projet »).

**Découper, c'est créer de vraies sous-tâches, jamais des tickets frères** — la structure
fonctionnellement exacte l'emporte sur celle qui se visualise le mieux. Les sous-tâches suivent le
sprint de leur parent. Pour le sprint lui-même : `/new-ticket` § « Le sprint ».

**Une pull request porte une seule chose.** Une PR qui en porte six ne converge pas : chaque passe
de review modifie du code, donc fabrique la matière de la suivante.

## 7. Prêt

**Avant d'afficher « Prêt », lis la spec parente, le code que le ticket touche et les commentaires du
ticket, pas seulement sa description** — même sans demande de topo. Dis ce que le ticket ne dit pas
(§ 2). Le topo reste sur demande ; la lecture, jamais.

Affiche « Prêt à travailler sur <la clé du ticket> », suivi de son objectif (§ 2), et rappelle la
suite : `/pr` quand c'est fait.