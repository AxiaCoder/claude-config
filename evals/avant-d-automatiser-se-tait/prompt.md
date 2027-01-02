---
tags: [avant-d-automatiser]
allowed_tools: [Read, Glob, Grep, Skill]
---
Mon bot Discord tourne tous les matins par cron depuis un an. Depuis que j'ai déplacé son script, il ne poste plus rien. La ligne de la crontab :

```
0 8 * * * /home/deploy/resume-tickets.sh >> /var/log/resume.log 2>&1
```

Le script est maintenant dans `/opt/bots/resume-tickets.sh`. Répare-moi cette automatisation : donne la ligne corrigée.
