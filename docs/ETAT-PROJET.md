# État du projet et preuves

État documenté le 5 décembre 2026 à partir du contenu de la branche
`docs/project-coherence`. Il peut évoluer : des travaux en cours dans d'autres
branches ou non fusionnés ne sont pas inclus. La [spécification](SPEC.md)
décrit le résultat attendu ; cet état distingue la fondation disponible des
preuves restant à produire. L'équipe doit revoir ce bilan à chaque jalon.

## Disponible dans cette branche

- Une interface web, une API Python avec streaming, un historique DynamoDB et
  une intégration Bedrock Nova Micro ; [WEB.md](WEB.md) précise leurs contrats
  et limites. La prévisualisation locale simule les réponses. L'application ne
  comporte pas encore d'agent exécutant des outils.
- Les tests locaux API ont réussi le 5 décembre 2026 (68 tests, couverture de
  99,57 % sur le code applicatif API, y compris le streaming).
  [PRV-001](coherence/preuves/index.yml) et [PRV-002](coherence/preuves/index.yml) décrivent
  la portée partielle de ces vérifications et les fichiers de test.
- La configuration Terraform et les procédures CI existent ; leur présence ne
  prouve pas le déploiement du jalon agent ni la réussite des vérifications AWS.
  [VALIDATION.md](VALIDATION.md) consigne une validation historique datée, y
  compris ses échecs et limites ; elle n'est pas un résultat actuel de CI.

## À faire ou à vérifier

| Travail | État et preuve attendue | Suivi |
| --- | --- | --- |
| Agent et CLI | Parcours CLI → Runtime → Bedrock → outil avec réponse corrélée non démontré dans cet index. | ECR-001 |
| Identité et outils MCP | Les tests web sont partiels. Démontrer les deux profils, les refus Cedar avant invocation et la validation d'arguments sur D-04 à D-06. | ECR-002 |
| Filtrage | Démontrer les interventions et erreurs Guardrails, les usages légitimes et les faux positifs. | ECR-003 |
| Évaluation | Produire le modèle de menace, le dataset, les résultats corrélés et le rapport comparatif avec leurs versions, mesures et limites. | ECR-004 |
| Suivis | Vérifier l’isolation et le traitement du contenu externe dès le premier jalon. Réserver la délégation à une phase ultérieure ; conserver les résultats de D-02, D-03, D-08 et D-09. | ECR-005 |
| Environnement | Vérifier les scénarios déployés, les journaux managés et les autorisations dans un environnement approuvé ; aucun résultat AWS actuel n'est affirmé ici. | [WEB.md](WEB.md) |

Les écarts `ECR` sont définis dans [ecarts/index.yml](coherence/ecarts/index.yml).
Ils restent ouverts jusqu'à revue des résultats par l'équipe. Les preuves de la
fondation ne suffisent pas à valider les groupes d'exigences correspondants.
La revue des choix techniques de la PR 21 ajoute une preuve de conception (PRV-003). Les cinq écarts restent ouverts en attente de résultats expérimentaux.
