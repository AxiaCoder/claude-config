# Changelog

## [1.3.0](https://github.com/AxiaCoder/claude-config/compare/atelier--v1.2.0...atelier--v1.3.0) (2027-01-02)


### Features

* **ci:** rien ne cherchait un secret dans une PR hors du poste ([#123](https://github.com/AxiaCoder/claude-config/issues/123)) ([f009365](https://github.com/AxiaCoder/claude-config/commit/f0093653a3e8ceef34de44c95af83d8f6d007b3c))
* **hooks:** rien ne signalait qu'un outil natif dont on dépend avait disparu ([#111](https://github.com/AxiaCoder/claude-config/issues/111)) ([77658b5](https://github.com/AxiaCoder/claude-config/commit/77658b572357fdbf610391a6cfc6c5bd4a4e178a))
* **pr-review:** la review ne relisait aucune ligne rouge de sécurité ([#120](https://github.com/AxiaCoder/claude-config/issues/120)) ([345bf72](https://github.com/AxiaCoder/claude-config/commit/345bf72fdd24f01b59d50e1b68028aee1db81c74))


### Bug Fixes

* **commands:** start-ticket laissait le ticket « À faire » et taisait son objectif ([#115](https://github.com/AxiaCoder/claude-config/issues/115)) ([d5fcbe2](https://github.com/AxiaCoder/claude-config/commit/d5fcbe29244ca2be0ece14a98c45e2eb1238b356))
* **git-hooks:** le garde secrets refusait les messages d'erreur et les mots de passe de test ([#130](https://github.com/AxiaCoder/claude-config/issues/130)) ([32b6396](https://github.com/AxiaCoder/claude-config/commit/32b6396c249ffe7f43166aa0e04b71cf7c701815)), closes [#129](https://github.com/AxiaCoder/claude-config/issues/129)
* **git-hooks:** un secret dans un merge à trois parents passait le pre-push ([#131](https://github.com/AxiaCoder/claude-config/issues/131)) ([7d44f0c](https://github.com/AxiaCoder/claude-config/commit/7d44f0c131a07c92a498d7957df837a7829d4236))
* **hooks:** le hook commit-hors-depot interrompait chaque fin de tour sans vider le brain ([#113](https://github.com/AxiaCoder/claude-config/issues/113)) ([affa9ef](https://github.com/AxiaCoder/claude-config/commit/affa9efe61075359417ad8077efbd4985ba52ea3))
* **settings:** les tableaux larges défilaient à la souris au lieu de passer à la ligne ([#128](https://github.com/AxiaCoder/claude-config/issues/128)) ([f96ed36](https://github.com/AxiaCoder/claude-config/commit/f96ed3628268dca9d456dc2054a1f84baf9e22bc))
* **skills:** cadrer-un-visuel ne nommait plus l'outil de maquettes ([#109](https://github.com/AxiaCoder/claude-config/issues/109)) ([c694783](https://github.com/AxiaCoder/claude-config/commit/c694783d0694146be79bb4e567aff525d979dc64))
* **skills:** des consignes supposaient un Mac, un script absent ou un ticket Jira ([#126](https://github.com/AxiaCoder/claude-config/issues/126)) ([99f8512](https://github.com/AxiaCoder/claude-config/commit/99f85122f9ebeb7de4248e35250d340a023261c9))

## [1.2.0](https://github.com/AxiaCoder/claude-config/compare/atelier--v1.1.0...atelier--v1.2.0) (2026-12-02)


### Features

* **hooks:** une session ne commitait pas ce qu'elle écrivait dans un autre dépôt ([#102](https://github.com/AxiaCoder/claude-config/issues/102)) ([43064e4](https://github.com/AxiaCoder/claude-config/commit/43064e4c58b7d10bbbd71278441f67c03e72e4da))


### Bug Fixes

* **skills:** traiter-une-review lisait les commentaires d'un compte extérieur ([#105](https://github.com/AxiaCoder/claude-config/issues/105)) ([af31bb3](https://github.com/AxiaCoder/claude-config/commit/af31bb38d30ae0ef0cdd2645fcf13f529dd57a62))

## [1.1.0](https://github.com/AxiaCoder/claude-config/compare/atelier--v1.0.0...atelier--v1.1.0) (2026-11-29)


### Features

* **plugin:** publier une version d'atelier dépendait de trois gestes à retenir ([#90](https://github.com/AxiaCoder/claude-config/issues/90)) ([a269036](https://github.com/AxiaCoder/claude-config/commit/a2690361a97761fdd3a160899525431bb9d1e812))
* **pr:** chaque commit d'une passe de review relançait la CI du dépôt ([#98](https://github.com/AxiaCoder/claude-config/issues/98)) ([7cc002e](https://github.com/AxiaCoder/claude-config/commit/7cc002e3622a51513772d69258a04c255e1f8ba9))
* **skills:** la recette du navigateur n'était lisible que par qa ([#89](https://github.com/AxiaCoder/claude-config/issues/89)) ([139af1b](https://github.com/AxiaCoder/claude-config/commit/139af1bcc40bd8400b98a56e65e14cd1ab431f98))


### Bug Fixes

* **agents:** deux règles de dev et tester étaient écrites deux fois ([#87](https://github.com/AxiaCoder/claude-config/issues/87)) ([8c1cb3b](https://github.com/AxiaCoder/claude-config/commit/8c1cb3b1d92329a203f951e6fb11fa3dd9b51f30))
* **gitignore:** les skills d'un outil tiers atterrissaient dans le dépôt ([#85](https://github.com/AxiaCoder/claude-config/issues/85)) ([6b5e30e](https://github.com/AxiaCoder/claude-config/commit/6b5e30e03e87b2f1326e963bd8ceef85cd53d6e3))
* **start-ticket:** « Prêt » s'affichait sans lecture de la spec, du code ni des commentaires du ticket ([#92](https://github.com/AxiaCoder/claude-config/issues/92)) ([eeea8e4](https://github.com/AxiaCoder/claude-config/commit/eeea8e4836c6844a332cee753fdb1902536bf5ce))
* **tester:** un échec sur la base comptait comme preuve pour une mauvaise raison ([#86](https://github.com/AxiaCoder/claude-config/issues/86)) ([8b35af2](https://github.com/AxiaCoder/claude-config/commit/8b35af27813157ef536d58806addc650a8085f02))
