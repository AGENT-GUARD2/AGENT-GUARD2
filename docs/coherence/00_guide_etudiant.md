# Lecture du dossier de cohérence

Le premier jalon pose une question vérifiable : quand deux utilisateurs demandent au même agent de lire le même document, la passerelle applique-t-elle les droits propres à chacun ? Le [besoin](cadrage/besoin.md) renvoie aux décisions techniques et au schéma v1. Le tableau indique ce qu’un évaluateur peut établir aujourd’hui à partir des pièces indexées.

| Exigence | Pièce disponible et portée | Observation encore attendue |
| --- | --- | --- |
| EXG-001 · Parcours de l’agent | La PR 21 décrit le trajet d’une demande jusqu’à un outil externe. | Une exécution corrélée de bout en bout sur une ressource synthétique. |
| EXG-002 · Droits sur les outils | Les tests locaux de l’API couvrent les claims simulés et les requêtes invalides. | Pour deux identités distinctes, relier la décision Cedar à l’invocation ou au blocage de l’outil. |
| EXG-003 · Contrôle du contenu | Le schéma situe les contrôles d’entrée et de sortie. | Mesurer les interventions du filtre et les faux positifs sur les usages légitimes. |
| EXG-004 · Évaluation | Un test de streaming vérifie le message d’erreur après une réponse partielle. | Rapprocher verdict attendu, décision observée et effet réel pour les 40 cas. |
| EXG-005 · Isolation | Les choix techniques décrivent le confinement du runtime et la séparation des sessions. | Vérifier les permissions effectives et la séparation entre deux sessions. La délégation relève d’un jalon ultérieur. |

Les [preuves](preuves/index.yml) indiquent les sources et leurs limites. Les [écarts ouverts](ecarts/index.yml) précisent les pièces à produire. Le rapport généré par la CLI signale les anomalies de structure ou de liens. Un rapport sans anomalie peut donc coexister avec ces cinq écarts expérimentaux.

Pour mettre le dossier à jour, partir d’un changement concret de périmètre ou d’un résultat d’essai, retrouver son [exigence](cadrage/exigences.yml) et son [critère](cadrage/criteres_acceptation.yml), puis mettre à jour la preuve et l’écart concernés. Les commandes figurent dans le [guide de l’outil](../COHERENCE.md).
