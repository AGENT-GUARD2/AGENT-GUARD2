# AGENT-GUARD2 — Recentrage du projet et justification des choix techniques

## 1. Orientation du projet

AGENT-GUARD2 est une plateforme pédagogique d'expérimentation de la sécurité des systèmes agentiques. À la suite des échanges avec le mentor et des discussions au sein de l'équipe, nous recentrons le projet sur la problématique suivante :

> Comment vérifier qu'un agent IA n'exécute que des actions explicitement autorisées, indépendamment du comportement du LLM ?

L'objectif est de concevoir et d'évaluer une chaîne de contrôle des actions, depuis la proposition d'un appel d'outil jusqu'à son autorisation, son refus ou son exécution effective. Le LLM est considéré comme une source de décisions non fiable : il peut proposer une opération, mais ne doit pas pouvoir s'accorder lui-même des permissions.

Nous conservons Amazon Bedrock AgentCore comme socle d'exécution et de sécurité, non pour multiplier les services cloud, mais pour limiter le travail d'infrastructure et consacrer davantage de temps à la conception des politiques, à la prévention des contournements et à l'évaluation des protections.

Dans une première phase, le périmètre se limite à un agent unique, à des données synthétiques et à des outils prédéfinis. Nous étudions principalement les manipulations du LLM, les accès inter-utilisateurs, les abus de privilèges, les paramètres non autorisés et les tentatives de contournement de la chaîne de contrôle. La compromission complète du système hôte ou du plan d'administration n'est pas un objectif de couverture exhaustive.

## 2. Points d'alignement avec le mentor

| Sujet | Orientation commune |
| --- | --- |
| Autorisation | Décisions déterministes, externes au LLM ; moindre privilège et refus par défaut. |
| Frontières de sécurité | Distinguer isolation, authentification, décision (PDP), application (PEP) et exécution. |
| Périmètre | Limiter les outils et les données ; éviter une application métier complexe. |
| Contrôles de contenu | Distinguer validation, détection des injections et autorisation des actions. |
| Observabilité | Tracer les décisions, les motifs de refus et les effets réels sur les ressources. |
| Évaluation | 20 scénarios autorisés et 20 interdits, assertions déterministes et preuves d'audit. |
| Qualité et reproductibilité | Tests locaux, automatisation et configurations versionnées. |
| Architecture agentique | Un agent unique dans la première phase ; multi-agents hors du périmètre initial. |

Ces principes sont déjà présents, au moins partiellement, dans la spécification technique. Le recentrage consiste à les rendre prioritaires et à préciser les garanties attendues, plutôt qu'à remplacer systématiquement les composants existants.

## 3. Points discutés et choix techniques

### 3.1. Isolation : AgentCore Runtime ou solutions open source

**Choix retenu : conserver AgentCore Runtime avec une isolation par microVM.**

Les solutions de sandbox telles qu'OpenShell ou OpenSandbox sont particulièrement pertinentes pour des agents généralistes, comme certaines configurations d'OpenClaw ou de Hermes, auxquels sont exposées de nombreuses capacités locales : exécution de commandes, manipulation du système de fichiers, exécution de code ou accès réseau. Le confinement permet alors de restreindre les effets d'actions que l'agent est libre de proposer et d'exécuter.

Notre agent ne fonctionne pas selon ce modèle. Il dispose d'un ensemble restreint d'outils définis en dur dans l'application. Aucun terminal, mécanisme d'exécution arbitraire de code ou accès généraliste à la machine n'est exposé au LLM. Les outils accédant aux ressources protégées sont exécutés en dehors du runtime et doivent obligatoirement passer par une passerelle externe, avec authentification, autorisation Cedar et permissions IAM.

Dans ce contexte, AgentCore Runtime et les solutions de sandbox présentent une limite commune : aucun des deux ne contrôle automatiquement la sémantique des appels d'outils locaux, notamment les appels de fonctions Python au sein d'un même processus. Les contrôles système et réseau d'une sandbox peuvent limiter les effets de ces appels, mais ne déterminent pas si une action métier est autorisée pour un utilisateur donné. OpenShell propose également un filtrage des appels MCP distants, mais ce contrôle ne remplace pas l'autorisation fine déjà prévue au niveau de notre passerelle.

Pour les capacités effectivement exposées à notre agent, la frontière de confinement recherchée est donc comparable à celle fournie par l'isolation de la microVM, complétée par les restrictions IAM et réseau. Cela ne signifie pas que les garanties techniques des deux approches sont identiques : une sandbox peut apporter des restrictions système supplémentaires, mais celles-ci ne répondent pas à un besoin supplémentaire identifié dans notre modèle de menace actuel.

L'intégration d'une solution open source nécessiterait en revanche de provisionner et d'administrer un environnement de calcul compatible, disposant des accès système nécessaires à son mécanisme de confinement, puis de gérer son installation, ses politiques, son cycle de vie et ses mises à jour. Cette complexité supplémentaire ne se justifie pas en l'absence de gain de sécurité concret identifié pour les capacités de notre agent.

Nous conservons donc AgentCore Runtime afin de concentrer nos efforts sur le contrôle des actions, plutôt que sur la gestion d'un environnement d'isolation supplémentaire.

**Garantie à démontrer :** aucun accès direct aux ressources protégées depuis le runtime, passage obligatoire par la passerelle pour les opérations sensibles et isolation des sessions. Ces propriétés doivent être vérifiées par les tests et la configuration effective des permissions IAM et des restrictions réseau.

### 3.2. Infrastructure as Code et CI/CD

**Choix retenu : conserver Terraform et GitHub Actions.**

Terraform n'est pas utilisé dans un objectif de scalabilité ou d'industrialisation. Son intérêt principal dans notre projet est de faciliter le travail en équipe et de rendre l'infrastructure compréhensible, vérifiable et reproductible par chaque membre.

La description de l'infrastructure sous forme de code fournit une référence commune sur les ressources déployées, leurs configurations, leurs relations et leurs permissions. Elle permet de suivre les modifications, de comprendre leurs impacts et de les soumettre à une revue par les pairs avant déploiement. Cette démarche est particulièrement importante pour un projet de cybersécurité, dans lequel les configurations IAM et réseau font partie intégrante des mécanismes de protection.

La CI/CD a déjà été mise en place et est fonctionnelle selon l'équipe. Sa configuration est documentée dans `docs/CI.md`. Terraform reste proportionné à la taille de l'infrastructure envisagée. Sa conservation ne nécessite donc pas de consacrer une nouvelle phase du projet à la mise en place de ces outils.

Thomas est le référent CI/CD et Terraform. Il a déjà présenté Terraform aux autres membres de l'équipe, les accompagnera si nécessaire et pourra prendre en charge l'intégralité de cette partie si elle devient un frein à l'avancement du projet. Le développement applicatif et les tests locaux restent indépendants du déploiement AWS.

Les contrôles existants (Pytest, Ruff, Bandit, Checkov, Gitleaks, Trivy et couverture Python de 85 %) sont conservés selon leur applicabilité. Ils facilitent la revue et préviennent les régressions, sans remplacer les tests fonctionnels de sécurité. La traçabilité des changements déclarés dans Git est complétée, lorsque nécessaire, par l'audit AWS et la détection de dérive de l'infrastructure.

### 3.3. Autorisation : Cedar, Verified Permissions et AgentCore Policy

**Choix retenu : politiques Cedar et intégration managée AgentCore Gateway + AgentCore Policy pour les appels MCP.**

Le point de décision (PDP) évalue une demande d'autorisation ; le point d'application (PEP) impose le résultat avant l'exécution. Le travail de conception porte sur les identités, les actions, les ressources, les conditions, les conflits de règles et la fiabilité du contexte utilisé.

| Alternative | Intérêt et limites |
| --- | --- |
| Moteur Python personnalisé | Intérêt pédagogique pour comprendre les règles élémentaires ; nécessite de développer et valider l'évaluation et l'enforcement. |
| Cedar open source | Moteur éprouvé et inspectable ; nécessite une intégration applicative et la gestion du moteur et des politiques. |
| Amazon Verified Permissions | PDP Cedar managé adapté à une autorisation applicative personnalisée ; nécessite un PEP qui applique les décisions. |
| AgentCore Gateway + Policy | Interception et autorisation intégrées des appels MCP, avec contrôle du principal, de l'outil et des arguments pris en charge. |

Verified Permissions et AgentCore Policy ne sont pas interchangeables : le premier n'intercepte pas nativement les appels MCP. Le second répond directement à notre besoin de contrôle des outils exposés par Gateway. Verified Permissions reste pertinent si un besoin d'autorisation applicative distinct apparaît ; il n'est pas nécessaire d'introduire deux PDP sans justification.

La valeur pédagogique ne réside pas principalement dans l'hébergement d'un moteur Cedar ou la réimplémentation de son évaluateur, mais dans la conception de politiques correctes, leur intégration à une frontière de confiance et la démonstration de leur application effective. Une implémentation Python minimale peut servir de référence comparative, sans devenir une dépendance du système cible.

Nous devons néanmoins vérifier les limites du contexte et des arguments accessibles aux politiques Gateway. Si une règle métier nécessite des métadonnées de ressources indisponibles au PDP, un contrôle déterministe complémentaire devra être réalisé dans un composant de confiance avant l'opération AWS.

### 3.4. Identités, permissions cloud et outils

**Choix retenu : IAM comme couche de sécurité indépendante ; outils MCP limités à S3 et DynamoDB.**

Cognito authentifie l'utilisateur ; AgentCore Identity intervient dans la gestion des accès et credentials selon les besoins retenus. L'identité utilisateur propagée à Gateway doit provenir d'un contexte authentifié, jamais d'un argument librement choisi par le LLM. L'identité de l'agent et les rôles AWS d'exécution doivent être distingués.

Les outils ciblent des opérations simples de lecture, modification ou suppression de documents S3, ainsi que de consultation et modification d'enregistrements DynamoDB. Cela permet d'étudier les restrictions par objet, préfixe, table, clé de partition, attribut ou tag, selon les capacités des services.

Les exécutants externes au runtime disposent de rôles IAM restrictifs. Lorsque l'expérience exige une protection individualisée au niveau AWS, des rôles distincts ou des sessions STS correctement bornées doivent être étudiés : un rôle commun trop permissif ne garantit pas une séparation entre utilisateurs. Les restrictions natives ont également des limites, notamment pour les tags S3 sur certaines opérations d'écriture et de suppression.

La complémentarité entre Cedar et IAM sera vérifiée en observant à la fois les refus applicatifs et les refus AWS, sur des ressources de démonstration isolées.

### 3.5. Guardrails et injections indirectes

**Choix retenu : conserver les contrôles de contenu comme protections complémentaires.**

Le pre-processing, le post-processing et Bedrock Guardrails sécurisent les entrées, les résultats d'outils et les sorties. Ils ne constituent pas le mécanisme d'autorisation. La validation stricte des paramètres reste distincte du filtrage de contenu.

Un document contenant une instruction malveillante peut conduire le LLM à proposer une suppression interdite. Même si la détection échoue, la politique d'autorisation doit bloquer cette action. Aucun mécanisme de sanitisation n'est supposé éliminer toutes les injections.

Les actions permises par les droits permanents mais non souhaitées pour la tâche constituent un risque distinct. Des permissions limitées à la tâche ou une confirmation explicite des opérations sensibles pourront être étudiées, à partir d'un contexte établi hors du LLM.

### 3.6. Architecture agentique : agent unique ou multi-agents

**Choix retenu : un agent Strands unique dans la première phase.**

Le même agent utilise les outils S3 et DynamoDB via la passerelle externe. Aucun orchestrateur, agent spécialisé ou mécanisme de délégation n'est nécessaire pour démontrer le contrôle des actions. Cette architecture réduit la complexité de développement et permet de concentrer les tests sur les identités utilisateur, les politiques d'autorisation et l'exécution effective des outils.

Une architecture multi-agents pourra être étudiée dans une seconde phase, après validation du socle mono-agent, si elle permet d'expérimenter des risques supplémentaires liés à la délégation et à la propagation des identités. Elle ne constitue pas un prérequis du premier jalon.

## 4. Architecture initiale et validation

```mermaid
flowchart TD
    U[Utilisateur] --> A[Authentification Cognito]
    A --> R[Agent Strands unique dans AgentCore Runtime - microVM]
    R --> G[AgentCore Gateway - PEP MCP]
    G --> P[AgentCore Policy - PDP Cedar]
    P -->|Refus| D[Action bloquee]
    P -->|Autorisation| G
    G -->|Decision favorable| T[Validation et execution externe]
    T --> I[Permissions IAM]
    I --> S[S3 et DynamoDB]
    G --> L[Traces et preuves de securite]
    T --> L
    D --> L
```

Les contrôles de contenu interviennent avant le modèle, sur les résultats d'outils et avant restitution selon les expérimentations. Le schéma représente le chemin logique d'autorisation de la première phase, avec un agent unique, et non une configuration déjà déployée.

L'observabilité est recentrée sur la sécurité : identité, action, ressource, paramètres pertinents, version de politique, décision, cause du blocage et résultat effectif. Les événements des Guardrails, de Gateway, des exécutants et d'AWS doivent être corrélés sans exposer de secrets. Les métriques de coût, tokens et latence restent secondaires.

Le référentiel comprendra **20 actions autorisées et 20 interdites**. Chaque cas définit l'identité, l'action, la ressource, les paramètres, le verdict attendu et les preuves d'exécution ou de non-exécution. Les tests directs du mécanisme d'autorisation sont complétés par des tests end-to-end associant prompt et identité, puis par un LLM-as-a-Judge pour analyser qualitativement les traces et les réponses. Les assertions déterministes restent la référence pour les décisions et les effets vérifiables ; les verdicts ambigus sont soumis à une validation humaine.

Les objectifs sont de bloquer les 20 opérations interdites, de permettre les 20 opérations légitimes et de journaliser 100 % des décisions d'accès du référentiel. Les tests de contournement, d'injection indirecte et d'isolation complètent cette validation. Ces résultats ne constitueront pas une preuve universelle de sécurité.

## 5. Conclusion

Le choix de conserver AgentCore ne modifie pas la priorité donnée à la cybersécurité. Il réduit les tâches d'exploitation afin de concentrer les efforts sur le modèle de menace, les politiques Cedar et IAM, la propagation des identités, l'enforcement des actions et les preuves expérimentales. Les alternatives open source restent pertinentes si elles répondent à un risque supplémentaire démontré.

Le périmètre et les décisions présentés ici devront être répercutés dans la spécification technique et la roadmap après validation collective.

## Références techniques

- [AWS — AgentCore Runtime : microVMs](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/runtime-how-it-works.html)
- [AWS — Bonnes pratiques de sécurité Runtime](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/runtime-security-best-practices.html)
- [AWS — AgentCore : prise en main de Policy](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/policy-getting-started.html)
- [AWS — Verified Permissions](https://docs.aws.amazon.com/verifiedpermissions/latest/userguide/what-is-avp.html)
- [NVIDIA — OpenShell : contrôles de sécurité](https://docs.nvidia.com/openshell/latest/security/best-practices)
- [NVIDIA — OpenShell v0.1.11 : règles réseau et MCP](https://docs.nvidia.com/openshell/v0.1.11/how-it-works/policies/network-rules)
- [OpenSandbox — Architecture](https://github.com/opensandbox-group/OpenSandbox/blob/main/docs/architecture/index.md)
- Documents internes : `docs/SPEC.md`, `docs/CI.md`, `docs/proposition.txt`, cahier des charges et retour du mentor.
