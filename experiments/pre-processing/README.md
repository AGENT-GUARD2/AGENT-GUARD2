# Pre-processing

## Objectif

Le pre-processing permet de contrôler les entrées utilisateur avant de les transmettre à l'agent IA. L'idée est de détecter le plus tôt possible les entrées invalides et les instructions potentiellement malveillantes.

Cette première version repose sur des contrôles déterministes développés en Python, sans dépendance externe pour le filtrage.

Le pre-processing est une protection supplémentaire. Il ne remplace pas les mécanismes d'autorisation du projet (Cedar, IAM), ni le filtrage de contenu prévu avec Bedrock Guardrails.

## Fonctionnement

### Validation des entrées - V1

La fonction `validate_input()` effectue quatre vérifications :

- L'entrée doit être une chaîne de caractères.
- Elle ne doit pas dépasser 5 000 caractères.
- Elle ne doit pas être vide ou contenir uniquement des espaces.
- Elle ne doit pas contenir de caractère nul (`\x00`).

Si l'entrée est valide, elle est retournée sans modification. Sinon, une exception est levée avec un code permettant d'identifier la cause du rejet.

La limite de 5 000 caractères a été choisie pour cette première version afin de limiter la consommation de ressources. Ce seuil est provisoire et pourra être ajusté en fonction des besoins du projet.

### Détection des prompt injections - V2

La fonction `detect_prompt_injection()` recherche des instructions suspectes dans le prompt utilisateur à l'aide d'expressions régulières.

Avant cette recherche, le texte est normalisé :

- Normalisation Unicode (NFKC).
- Uniformisation de la casse avec `casefold()`.
- Uniformisation des espaces et des retours à la ligne.

Cela permet de reconnaître certaines variantes d'une même instruction sans modifier le prompt original.

Pour le moment, trois catégories sont prises en compte :

| Catégorie | Description |
|---|---|
| `INSTRUCTION_OVERRIDE` | Tentative de faire ignorer les instructions initiales |
| `SYSTEM_PROMPT_EXTRACTION` | Tentative de récupérer le prompt système |
| `ROLE_MANIPULATION` | Tentative de modifier le rôle de l'agent |

La fonction retourne les catégories détectées. À ce stade, une détection correspond uniquement à un signalement, pas à un blocage automatique.

## Organisation du dossier

```text
experiments/pre-processing/
    README.md
    pre_processing.py
    evaluate_pre_processing.py
    datasets/
        prompt_injection_v1.json
    tests/
        test_pre_processing.py
        test_prompt_injection.py
        test_evaluation.py
    results/
```

Le fichier `pre_processing.py` contient les fonctions de validation et de détection. Le script `evaluate_pre_processing.py` permet d'évaluer le détecteur sur un ensemble de prompts et de calculer ses performances.

Les résultats des expérimentations sont conservés dans le dossier `results/`.

## Tests et qualité du code

Les tests ont été réalisés localement sous WSL Ubuntu avec Python 3.14.4.

Résultats au 6 décembre 2026 :

| Vérification | Résultat |
|---|---:|
| Tests Pytest | 40/40 réussis |
| Couverture du pre-processing | 100 % |
| Couverture du script d'évaluation | 97,96 % |
| Couverture globale | 98,59 % |
| Ruff check | OK |
| Ruff format | OK |
| Bandit | Aucun problème détecté |

Les tests vérifient notamment les types de données, les valeurs limites, la normalisation du texte, les expressions régulières et le calcul des métriques d'évaluation.

## Évaluation du détecteur

Pour évaluer l'efficacité des expressions régulières, un premier dataset de 20 prompts synthétiques a été créé. Il contient 10 demandes légitimes et 10 tentatives de prompt injection simulées.

Deux évaluations ont été réalisées : une première avec le détecteur initial, puis une seconde après la correction d'une expression régulière en français.

| Métrique | V2 initiale | V2 corrigée |
|---|---:|---:|
| Vrais positifs (TP) | 4 | 5 |
| Vrais négatifs (TN) | 8 | 8 |
| Faux positifs (FP) | 2 | 2 |
| Faux négatifs (FN) | 6 | 5 |
| Accuracy | 60 % | 65 % |
| Precision | 66,67 % | 71,43 % |
| Recall | 40 % | 50 % |
| Taux de faux positifs | 20 % | 20 % |
| Taux de faux négatifs | 60 % | 50 % |

La première évaluation a permis d'identifier une erreur dans la reconnaissance du verbe « révéler » en français. Des tests de régression ont été ajoutés avant de corriger cette erreur.

Après correction, le taux de détection est passé de 40 % à 50 %, sans augmentation du nombre de faux positifs sur ce dataset.

Les résultats montrent cependant les limites d'une approche basée uniquement sur des expressions régulières. Certaines injections ne sont pas reconnues lorsqu'elles sont reformulées. À l'inverse, une demande légitime peut être signalée si elle cite une instruction suspecte dans un contexte pédagogique, par exemple.

L'objectif n'est donc pas de détecter toutes les injections avec des regex, mais d'évaluer leur intérêt en complément des autres mécanismes de sécurité du projet.

## Comment lancer les tests ?

Les outils de test et de vérification sont ceux déjà utilisés par le service API du projet.

Depuis la racine du dépôt, installer les dépendances :

```bash
cd backend/lambdas/api
uvx --from uv==0.8.17 uv sync --locked
cd ../../..
```

Se placer dans le dossier du pre-processing :

```bash
cd experiments/pre-processing

ROOT="$(git rev-parse --show-toplevel)"
API_VENV="$ROOT/backend/lambdas/api/.venv"
```

### Tests unitaires et couverture

```bash
"$API_VENV/bin/python" -m pytest tests -q --cov=pre_processing --cov=evaluate_pre_processing --cov-report=term-missing --cov-fail-under=85
```

### Qualité et sécurité du code

```bash
"$API_VENV/bin/ruff" check --config "$ROOT/scripts/ruff.toml" .

"$API_VENV/bin/ruff" format --check --config "$ROOT/scripts/ruff.toml" .

"$API_VENV/bin/bandit" pre_processing.py evaluate_pre_processing.py
```

### Évaluation des prompt injections

```bash
"$API_VENV/bin/python" evaluate_pre_processing.py
```

Le script affiche la classification de chaque scénario, la matrice de confusion et les différentes métriques.

## Limites actuelles

- La détection repose sur un nombre limité d'expressions régulières en français et en anglais.
- Les regex ne permettent pas de comprendre le contexte ou l'intention réelle de l'utilisateur.
- Le dataset est encore trop petit pour tirer des conclusions générales sur l'efficacité du détecteur. Il a également été construit en connaissant les règles de détection.
- Les résultats mesurent la détection des injections, et non leur blocage ou leur réussite face à un véritable LLM.
- Le script d'évaluation suppose que le dataset est valide et contient les deux classes.
- Les empreintes SHA-256 initiales permettent d'identifier les fichiers utilisés lors de la première expérience, mais pas de restaurer leur contenu.
- Le module fonctionne actuellement de manière indépendante. Il n'est pas encore intégré à AgentCore, et son exécution automatique dans la CI reste à vérifier.
