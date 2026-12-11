# Cohérence documentaire

L'outil externe [assistant-IA-projets](https://github.com/charroux/assistant-IA-projets)
aide à relier besoin, exigences, conception et preuves. Il fonctionne à part de
l'application AGENT-GUARD et n'est ni déployé ni utilisé pour contrôler ses agents.

## Installer et vérifier

Installer Python 3.11 ou plus récent. Dans un dossier séparé du projet :

```sh
git clone https://github.com/charroux/assistant-IA-projets.git
cd assistant-IA-projets
git checkout b9c0eae
python3 -m venv .venv
.venv/bin/python -m pip install .
```

Sous Windows, utiliser `.venv\Scripts\python` et `.venv\Scripts\coherence`.
Les fichiers de l’outil sont regroupés dans `docs/coherence/`. Depuis la racine AGENT-GUARD2, remplacer `<outil>` par le chemin du clone :

```sh
<outil>/.venv/bin/coherence start --root docs/coherence
<outil>/.venv/bin/coherence check --root docs/coherence
<outil>/.venv/bin/coherence impact EXG-002 --root docs/coherence
<outil>/.venv/bin/coherence report --root docs/coherence
```

`check`, `start` et `impact` sont locaux et sans IA ; `report` écrit un rapport
local ignoré par Git. Les avertissements sur les preuves manquantes indiquent du
travail restant, pas une validation automatique. `check --strict` échoue aussi
sur les avertissements. Ne pas lancer `coherence init` dans ce dépôt existant :
il exige une destination vide et son modèle contient des fichiers déjà présents.

## Maintenir l'index

`docs/SPEC.md` détaille les scénarios. Pour le périmètre du premier jalon, suivre les [choix techniques de la PR 21](https://github.com/AGENT-GUARD2/AGENT-GUARD2/blob/1137699d9b3224838398c3caf8a0fab7be30678c/docs/CHOIX_TECHNIQUES.md). Le [cahier des charges](Cahier%20des%20charges%20-%20Agent%20guard%20equipe%202.md) précise les exigences et les critères de recette du premier jalon. Les
entrées `EXG` regroupent les références d'origine `EF` afin de respecter le
format à trois chiffres de l'outil ; elles ne prétendent pas être une conversion
exhaustive des exigences. Les critères `CRT` pointent vers les scénarios détaillés
et les composants `CPT` décrivent l'architecture cible. Aucun statut n'est
validé automatiquement. Compléter l'index à mesure que le projet progresse et
vérifier sa cohérence avec les documents de référence.

Ajouter dans `docs/coherence/preuves/index.yml` uniquement des preuves réellement disponibles,
liées aux exigences correspondantes et accompagnées de leurs limites. Les preuves de la fondation web sont partielles et ne valident pas les contrôles
agent. La preuve de conception PRV-003 ne remplace pas les résultats des essais. Confirmer avec l'établissement le campus,
le calendrier et la grille pédagogique avant de les renseigner.

## Utiliser Bedrock pour les commandes IA

Le lanceur du dépôt utilise l'API Responses compatible OpenAI de Bedrock avec le
client existant de l'outil. Il ne modifie pas le code du dépôt externe. Activer
l'environnement virtuel de l'outil pour que `coherence` soit dans le PATH, puis
configurer la région et une clé API Bedrock dans le terminal :

```sh
source <outil>/.venv/bin/activate
export AWS_REGION=eu-west-3
# Fournir AWS_BEARER_TOKEN_BEDROCK par un moyen sécurisé, sans l'écrire dans Git.
scripts/coherence-bedrock.sh ask "Quelles preuves restent à indexer ?" --root docs/coherence
scripts/coherence-bedrock.sh propose "Examiner la traçabilité des exigences" --root docs/coherence
scripts/coherence-bedrock.sh audit --root docs/coherence
```

La clé doit être une [clé API Bedrock](https://docs.aws.amazon.com/bedrock/latest/userguide/api-keys.html),
pas une clé OpenAI ; les identifiants AWS CLI seuls ne suffisent pas à ce client.
Le lanceur impose le profil `global.amazon.ergo-1.0` pour les commandes IA et refuse `--model`. Ce profil global peut traiter des données hors de la région demandée ; vérifier que cela est autorisé avant utilisation. Le lanceur impose l'endpoint
`bedrock-runtime` et n'utilise pas une éventuelle clé OpenAI existante. Les
permissions Bedrock nécessaires et la disponibilité du modèle doivent être
vérifiées dans le compte autorisé. L'appel réel peut engendrer des coûts.
Voir la [documentation AWS sur l'API Responses](https://docs.aws.amazon.com/bedrock/latest/userguide/inference-responses-api.html).

Utiliser ce lanceur pour toutes les commandes IA : l'exécutable `coherence`
direct conserve son comportement d'origine et peut appeler OpenAI. Les commandes
sans IA peuvent continuer à être exécutées directement. L'outil transmet
`store=false`, conserve ses contrôles de fichiers et demande toujours une
revue humaine des propositions.

## État du projet

Voir [l'état des réalisations et les travaux ouverts](ETAT-PROJET.md). Les
écarts structurés dans `docs/coherence/ecarts/index.yml` relient les travaux non terminés aux
exigences, critères et preuves partielles.

## IA et confidentialité

L'assistance et l'évaluation IA sont désactivées dans `docs/coherence/confidentialite.yml`.
Avant de les activer, l'équipe doit confirmer les autorisations applicables,
définir une liste minimale de fichiers autorisés et de chemins modifiables, et
choisir un modèle et un fournisseur autorisés. Ne jamais placer de clé API dans
Git. Les commandes `ask`, `propose` et `audit` envoient du contexte à Bedrock
lorsqu'elles passent par le lanceur et peuvent générer des coûts. Leur détection de secrets ne remplace pas
la revue des données. Consigner les usages selon les consignes de l'école.

`propose` écrit une proposition locale ignorée ; relire son contenu et son diff
avant `apply`. Éviter `apply --commit` : les règles de ce dépôt exigent une
autorisation explicite avant chaque commit. L'audit exige un dépôt Git propre.
Les règles de `AGENTS.md` continuent de s'appliquer à tous les changements.
