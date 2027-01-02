# Surcharge de `/pr` : les évals des skills

Avant d'ouvrir la PR, `git diff --name-only <base>...HEAD` : pour chaque `skills/<skill>/` touché,

- **le skill a des cas `evals/<skill>-*`** : lancer `sh scripts/evals.sh <skill>`, sans demander. Rouge → la PR ne
  s'ouvre pas. Le résultat se cite dans « Ce qui a été vérifié » ;
- **il n'en a pas** : rien à lancer, une ligne le dit dans « Ce que ça ne fait pas ».
