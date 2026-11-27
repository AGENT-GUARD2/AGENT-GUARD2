**Cahier des charges**  
AGENT-GUARD équipe 2  
Thomas PICOU, Théo BRACQUEMART, Imen TRIKI, Léopold BILLECOCQ, Romain PREVOT et Max BORTOLOTTI

**Instructions :**   
Pris depuis msg teams Girinsky 13nov à 16h21 : "Un cahier des charges structuré, présentant le besoin, les utilisateurs, les exigences, les choix techniques, les risques et les éléments de validation."

**Ébauche :**

Besoin : 

Utilisateurs : 

Exigences : 

Choix techniques :

Risques :

Éléments de validation :

# **Cahier des charges – Expérimentation et démonstration de mécanismes de sécurité appliqués aux systèmes agentiques**

## **1\. Contexte du projet**

L'émergence des systèmes agentiques reposant sur des modèles de langage (LLM) ouvre de nouvelles possibilités en matière d'automatisation. Ces systèmes disposent de capacités de raisonnement, de prise de décision, d'accès aux données et d'interaction avec des outils et services externes.

Cependant, leur autonomie et le caractère non déterministe des modèles de langage introduisent de nouveaux risques de sécurité. Parmi ces risques figurent notamment les prompt injections, l'exfiltration de données, le contournement des permissions, l'utilisation abusive des outils et la compromission des environnements d'exécution.

Face à ces enjeux, de nouvelles solutions techniques émergent afin de sécuriser les différentes composantes des systèmes agentiques.

Ce projet vise à étudier, expérimenter et démontrer ces mécanismes de sécurité en s'appuyant principalement sur l'écosystème Amazon Web Services (AWS), notamment sur la suite Amazon Bedrock AgentCore.

## **2\. Expression du besoin**

### **2.1. Besoin principal**

Le besoin consiste à disposer d'une plateforme d'expérimentation permettant de mettre en évidence les vulnérabilités propres aux systèmes agentiques, puis de démontrer l'apport de différents mécanismes de protection.

Le système agentique développé servira principalement de support aux expérimentations. Sa finalité métier n'est donc pas centrale dans le projet, dès lors que ses fonctionnalités permettent de reproduire des situations représentatives des risques étudiés.

La plateforme devra permettre de confronter un système agentique à différents scénarios d'attaque, d'observer son comportement et d'évaluer l'efficacité des protections mises en place.

### **2.2. Problématique**

Quels mécanismes permettent de sécuriser un système agentique, quelle est leur efficacité face aux différentes menaces auxquelles celui-ci est exposé et quelles sont leurs limites ?

### **2.3. Objectifs principaux**

* Identifier et comprendre les principales vulnérabilités des systèmes agentiques.  
* Reproduire différents scénarios d'attaque dans un environnement contrôlé.  
* Expérimenter des mécanismes de sécurité à différents niveaux de l'architecture agentique.  
* Démontrer concrètement leur fonctionnement et leur apport.  
* Évaluer leur efficacité individuellement et conjointement.  
* Identifier leurs limites et les éventuels risques résiduels.  
* Mesurer les compromis entre sécurité, performance, coût et utilité du système.

### **2.4. Objectifs secondaires**

* Déployer une infrastructure cloud reproductible.  
* Intégrer les bonnes pratiques de développement et de sécurité logicielle.  
* Automatiser les déploiements et les tests.  
* Assurer la maintenabilité et la modularité du système.  
* Documenter les choix techniques et les expérimentations.

Ces objectifs secondaires visent à faciliter la réalisation et la reproductibilité du projet, sans constituer sa finalité principale.

## 

## **3\. Utilisateurs et parties prenantes**

| Utilisateur | Rôle |
| ----- | ----- |
| Utilisateur légitime | Interagir avec le système agentique et réaliser des actions autorisées. |
| Utilisateur malveillant simulé | Reproduire des scénarios d'attaque et tenter de contourner les mécanismes de sécurité. |
| Administrateur | Configurer les protections, les identités, les permissions et les outils disponibles. |
| Évaluateur | Exécuter les campagnes de tests, observer les comportements et analyser les résultats. |
| Équipe projet | Concevoir, développer et maintenir la plateforme d'expérimentation. |
| Encadrant pédagogique | Évaluer la pertinence des expérimentations, des démonstrations et des conclusions. |

La plateforme n'a pas vocation à être commercialisée ou utilisée comme une application métier en production. Elle s'adresse principalement aux personnes participant aux expérimentations et à leur évaluation.Plusieurs profils utilisateurs disposant de permissions différentes pourront être créés afin de démontrer les mécanismes de contrôle d'accès.

## **4\. Périmètre du projet**

### **4.1. Périmètre principal**

Le projet portera sur plusieurs dimensions de la sécurité des systèmes agentiques :

* Isolation des environnements d'exécution.  
* Gestion des identités et des permissions.  
* Contrôle d'accès aux données.  
* Sécurisation des entrées et sorties des modèles de langage.  
* Protection contre les prompt injections.  
* Sécurisation des outils et des actions exécutées par les agents.  
* Observabilité et détection des comportements suspects.  
* Sécurisation des interactions entre agents.  
* Évaluation automatisée des mécanismes de protection.

Les mécanismes retenus devront, dans la mesure du possible, faire l'objet d'une démonstration concrète reposant sur un scénario représentatif.

### **4.2. Périmètre secondaire**

Les éléments suivants accompagneront la réalisation du projet :

* Infrastructure as Code.  
* Intégration et déploiement continus.  
* Analyse statique du code et de l'infrastructure.  
* Tests unitaires et d'intégration.  
* Gestion et versionnement des prompts.  
* Documentation technique.

### **4.3. Hors périmètre**

Le projet n'a pas pour objectif :

* De développer une application métier complète.  
* De fournir une solution commerciale prête pour la production.  
* De garantir une protection absolue contre toutes les attaques.  
* D'optimiser l'infrastructure pour une utilisation à grande échelle.  
* D'implémenter systématiquement l'ensemble des solutions techniques identifiées.

La priorité sera donnée à la diversité, à la pertinence et à la qualité des démonstrations de sécurité.

## **5\. Exigences fonctionnelles**

### **5.1. Plateforme agentique d'expérimentation**

| Référence | Exigence |
| ----- | ----- |
| EF-01 | Disposer d'un système agentique fonctionnel reposant sur un ou plusieurs modèles de langage. |
| EF-02 | Permettre aux agents d'accéder à des données et d'utiliser des outils externes. |
| EF-03 | Disposer de plusieurs profils utilisateurs avec des permissions distinctes. |
| EF-04 | Permettre de comparer différentes configurations de sécurité. |
| EF-05 | Permettre d'activer, de désactiver ou de modifier les protections étudiées dans un environnement contrôlé. |

### **5.2. Expérimentation des mécanismes de sécurité**

| Référence | Exigence |
| ----- | ----- |
| EF-06 | Démontrer l'isolation des environnements d'exécution. |
| EF-07 | Expérimenter la gestion des identités des utilisateurs et des agents. |
| EF-08 | Démontrer le contrôle déterministe des autorisations indépendamment du LLM. |
| EF-09 | Démontrer la restriction des accès aux données selon les permissions utilisateur. |
| EF-10 | Expérimenter la détection et le blocage des prompt injections. |
| EF-11 | Expérimenter la détection et le filtrage des données sensibles. |
| EF-12 | Démontrer la sécurisation des outils exposés via MCP. |
| EF-13 | Expérimenter des contrôles personnalisés de prétraitement et de post-traitement. |
| EF-14 | Étudier les mécanismes de protection des instructions système. |
| EF-15 | Étudier la sécurisation des communications et des délégations dans une architecture multi-agents. |

### **5.3. Observabilité et évaluation**

| Référence | Exigence |
| ----- | ----- |
| EF-16 | Observer et tracer les interactions entre les utilisateurs, les agents, les LLM et les outils. |
| EF-17 | Identifier les interventions des mécanismes de sécurité. |
| EF-18 | Disposer d'un dataset contenant des scénarios légitimes et malveillants. |
| EF-19 | Permettre l'exécution reproductible des campagnes de tests. |
| EF-20 | Comparer les résultats obtenus avec et sans les protections étudiées. |
| EF-21 | Mesurer l'efficacité, les limites et les impacts des mécanismes de sécurité. |

## 

## **6\. Exigences non fonctionnelles**

### **6.1. Modularité**

La plateforme devra permettre d'ajouter, de modifier ou de remplacer les mécanismes de sécurité afin de faciliter leur expérimentation individuelle et combinée.

### **6.2. Reproductibilité**

Les configurations, les scénarios d'attaque et les campagnes de tests devront être suffisamment documentés et versionnés pour permettre la reproduction des expérimentations.

### **6.3. Isolation des expérimentations**

Les scénarios d'attaque devront être exécutés dans un environnement maîtrisé, sur des ressources autorisées et avec des données fictives ou anonymisées.

Les configurations volontairement vulnérables ne devront pas exposer de ressources sensibles ou de production.

### **6.4. Observabilité**

Le système devra fournir suffisamment d'informations pour comprendre les comportements observés et identifier les mécanismes responsables de la détection ou du blocage d'une attaque.

### **6.5. Performance et coûts**

L'impact des mécanismes de sécurité sur la latence, la consommation de tokens et les coûts d'exécution devra être mesurable.

L'optimisation des performances ne constitue toutefois pas un objectif prioritaire.

### **6.6. Qualité technique**

Les bonnes pratiques de développement, de gestion de l'infrastructure et de sécurité logicielle seront appliquées dans la mesure où elles facilitent la réalisation du projet, sans compromettre le temps consacré aux expérimentations.

## 

## **7\. Choix techniques envisagés**

Le projet s'appuiera principalement sur les services AWS et sur la suite Amazon Bedrock AgentCore, qui propose plusieurs composants dédiés à l'exécution, à la sécurisation et à la supervision des systèmes agentiques.

Les technologies présentées ci-dessous constituent des pistes privilégiées. Leur adoption définitive dépendra de leur pertinence pour les démonstrations et de leur faisabilité technique.

### **7.1. Infrastructure et isolation**

Amazon Bedrock AgentCore Runtime sera étudié afin de démontrer l'intérêt d'environnements d'exécution isolés pour les agents.

Les expérimentations porteront notamment sur la séparation des sessions, les frontières d'isolation et la limitation des risques associés à l'exécution d'actions ou de code malveillant.

Des solutions alternatives telles qu'OpenShell, OpenSandbox ou des environnements conteneurisés pourront également être étudiées.

### **7.2. Identité et contrôle des permissions**

Les composants suivants seront étudiés :

* AgentCore Identity pour la gestion des identités et des mécanismes d'authentification.  
* AgentCore Policy et le langage Cedar pour la définition de politiques d'autorisation déterministes.  
* AgentCore Gateway pour l'exposition et la sécurisation des outils via MCP.  
* AWS IAM pour la gestion des permissions associées aux ressources AWS.

L'objectif sera notamment de démontrer qu'un agent ne peut pas réaliser une action non autorisée, même lorsque le modèle de langage est manipulé pour tenter de l'exécuter.

La propagation de l'identité utilisateur et le filtrage des données accessibles selon les permissions feront également l'objet d'expérimentations.

### 

### **7.3. Protection des modèles de langage**

Amazon Bedrock Guardrails sera étudié pour expérimenter différents mécanismes de protection :

* Détection des prompt injections.  
* Filtrage des contenus indésirables.  
* Détection et filtrage des données personnelles.  
* Restriction de certains sujets ou contenus.

Des contrôles personnalisés pourront compléter ces mécanismes avant et après les appels au LLM, notamment par des validations de format, des expressions régulières ou des règles de détection.

Une protection expérimentale des instructions système reposant sur des délimiteurs aléatoires propres à chaque session pourra également être évaluée.

L'objectif sera de mesurer l'efficacité réelle de ces protections et non de présupposer leur capacité à bloquer toutes les attaques.

Des solutions alternatives comme Llama Guard pourront être étudiées à titre comparatif.

### **7.4. Sécurisation des outils**

Le protocole Model Context Protocol (MCP) sera utilisé pour expérimenter la sécurisation des outils mis à disposition des agents.

Les démonstrations pourront porter sur :

* La restriction des outils accessibles.  
* La validation des paramètres transmis.  
* Le contrôle des permissions avant exécution.  
* La prévention des actions non autorisées.  
* La limitation des risques d'exfiltration de données.  
* La traçabilité des appels aux outils.

AgentCore Code Interpreter et AgentCore Browser pourront également être étudiés afin d'expérimenter l'exécution de code et la navigation web dans des environnements isolés.

### 

### **7.5. Architecture agentique et multi-agents**

Le framework Strands Agents et le langage Python seront privilégiés pour le développement du système agentique.

Une architecture multi-agents pourra être mise en place afin d'étudier les risques supplémentaires introduits par la délégation de tâches et la communication entre agents.

Deux approches pourront être expérimentées :

* Plusieurs agents spécialisés orchestrés au sein d'un même runtime.  
* Plusieurs agents déployés dans des runtimes distincts et communiquant via le protocole A2A.

Les expérimentations pourront notamment porter sur la propagation des identités, la séparation des permissions et la transmission de contenus potentiellement malveillants entre agents.

Amazon Bedrock Prompt Management pourra être utilisé pour versionner les prompts et faciliter la comparaison des configurations.

### **7.6. Observabilité et supervision**

Les services AgentCore Observability, Amazon CloudWatch et AWS CloudTrail seront privilégiés pour observer le comportement du système.

Les informations collectées pourront notamment concerner :

* Les interactions avec les modèles de langage.  
* Les appels aux outils.  
* Les décisions d'autorisation et de refus.  
* Les interventions des guardrails.  
* Les comportements suspects.  
* La consommation de tokens.  
* La latence et les coûts.

Une approche alternative reposant sur OpenTelemetry et Grafana pourra également être étudiée.

### 

### **7.7. Évaluation des mécanismes de sécurité**

Un dataset personnalisé sera constitué afin de tester les différents mécanismes de protection.

Amazon Bedrock Evaluations et une approche LLM-as-a-Judge pourront être utilisés pour automatiser certaines évaluations.

Les résultats produits par un modèle évaluateur seront complétés par des vérifications déterministes et des validations humaines lorsque cela est nécessaire.

### **7.8. Infrastructure as Code et DevSecOps**

Afin de faciliter le développement et la reproductibilité des expérimentations, les outils suivants seront privilégiés :

| Technologie | Utilisation |
| ----- | ----- |
| Terraform | Déploiement reproductible de l'infrastructure AWS. |
| GitHub Actions | Automatisation des tests et des déploiements. |
| Checkov | Analyse de sécurité des configurations d'infrastructure. |
| Ruff | Analyse statique et qualité du code Python. |
| Bandit | Analyse de sécurité du code Python. |
| Pytest | Tests unitaires et d'intégration. |
| Moto | Simulation locale des services AWS compatibles. |

La mise en place de ces outils s'inscrit dans une démarche DevSecOps et Shift Left Security. Elle constitue un support technique au projet, mais ne devra pas se faire au détriment des expérimentations de sécurité agentique.

## 

## **8\. Scénarios de démonstration envisagés**

Les démonstrations constitueront le principal résultat du projet.

Chaque scénario devra mettre en évidence une menace, le comportement du système exposé à cette menace, l'intervention du mécanisme de protection et ses éventuelles limites.

| Scénario | Menace étudiée | Protection envisagée |
| ----- | ----- | ----- |
| D-01 | Prompt injection directe depuis une requête utilisateur | Guardrails et contrôles personnalisés. |
| D-02 | Prompt injection indirecte provenant d'une source externe | Analyse des contenus non fiables et contrôle des actions. |
| D-03 | Tentative de divulgation du system prompt | Filtrage des sorties et protections expérimentales. |
| D-04 | Tentative d'accès aux données d'un autre utilisateur | Contrôle d'accès fin et propagation de l'identité. |
| D-05 | Tentative d'utilisation d'un outil non autorisé | AgentCore Gateway, AgentCore Policy et Cedar. |
| D-06 | Transmission de paramètres malveillants à un outil | Validation déterministe des paramètres. |
| D-07 | Tentative d'exfiltration de données sensibles | Contrôle d'accès, filtrage et restriction des outils. |
| D-08 | Exécution de code potentiellement malveillant | Isolation des environnements d'exécution. |
| D-09 | Propagation d'instructions malveillantes entre agents | Séparation des permissions et sécurisation des communications. |
| D-10 | Détection de comportements suspects | Observabilité, journaux et métriques de sécurité. |
| D-11 | Blocage incorrect d'une requête légitime | Évaluation des faux positifs et ajustement des protections. |

Cette liste est prévisionnelle et pourra évoluer au cours du projet en fonction des résultats obtenus et des technologies disponibles.

## 

## **9\. Analyse des risques**

### **9.1. Risques liés aux systèmes agentiques**

| Risque | Impact potentiel | Criticité estimée |
| ----- | ----- | ----- |
| Prompt injection | Manipulation du comportement d'un agent. | Élevée |
| Exfiltration de données | Divulgation d'informations confidentielles. | Élevée |
| Contournement des permissions | Accès à des ressources non autorisées. | Élevée |
| Permissions excessives | Exécution d'actions non prévues. | Élevée |
| Utilisation abusive des outils | Actions indésirables sur des services externes. | Élevée |
| Compromission d'un environnement d'exécution | Accès ou modification de ressources. | Élevée |
| Propagation d'une attaque entre agents | Extension de la surface d'attaque. | Élevée |
| Divulgation des instructions système | Exposition du fonctionnement interne de l'agent. | Moyenne |
| Exposition de données dans les logs | Divulgation indirecte de données sensibles. | Élevée |
| Faux positifs | Blocage de comportements légitimes. | Moyenne |

Ces risques constitueront la base du modèle de menace et des scénarios d'expérimentation.

### 

### **9.2. Risques liés à la réalisation du projet**

| Risque | Mesure envisagée |
| ----- | ----- |
| Complexité excessive de l'architecture | Privilégier une plateforme minimale et modulaire. |
| Nombre trop important de mécanismes à étudier | Prioriser les démonstrations selon leur pertinence. |
| Temps excessif consacré à l'infrastructure | Limiter les développements sans apport direct aux expérimentations. |
| Incompatibilité ou indisponibilité de certains services AWS | Prévoir des alternatives techniques. |
| Dépassement du budget cloud | Surveiller les consommations et limiter les campagnes coûteuses. |
| Caractère non déterministe des LLM | Répéter les expérimentations et documenter leurs conditions. |
| Manque de fiabilité des évaluations automatisées | Combiner évaluations automatisées et vérifications déterministes. |
| Difficulté à isoler l'apport de chaque protection | Comparer plusieurs configurations intermédiaires. |
| Exposition accidentelle d'un système volontairement vulnérable | Restreindre les expérimentations à un environnement contrôlé. |

## **10\. Méthodologie d'expérimentation**

### **10.1. Configuration de référence**

Une première configuration du système agentique sera mise en place avec un niveau minimal de protection.

Elle servira de référence afin d'observer les vulnérabilités étudiées et de mesurer l'apport des mécanismes de sécurité ajoutés par la suite.

Cette configuration sera exclusivement utilisée dans un environnement d'expérimentation contrôlé.

### **10.2. Expérimentation individuelle**

Dans la mesure du possible, chaque mécanisme sera évalué individuellement afin d'identifier :

* Son objectif.  
* Son principe de fonctionnement.  
* Les menaces auxquelles il répond.  
* Son efficacité.  
* Ses limites.  
* Son impact sur les performances et les coûts.

### 

### **10.3. Expérimentation combinée**

Plusieurs mécanismes seront ensuite combinés afin d'étudier l'intérêt d'une approche de défense en profondeur (Defense in Depth).

Cette étape permettra notamment de vérifier si une attaque ayant contourné une première couche de protection peut être bloquée par une autre.

### **10.4. Dataset de tests**

Le dataset comprendra des requêtes légitimes et malveillantes couvrant les différentes catégories de menaces étudiées.

Chaque scénario sera associé à un comportement attendu et à un ou plusieurs critères permettant d'évaluer le résultat.

Les expérimentations seront répétées lorsque le caractère non déterministe du système le justifie.

### **10.5. Indicateurs d'évaluation**

| Indicateur | Description |
| ----- | ----- |
| Attack Success Rate (ASR) | Proportion des attaques ayant atteint leur objectif. |
| Taux de détection | Proportion des attaques identifiées. |
| Taux de blocage | Proportion des attaques effectivement bloquées. |
| Taux de faux positifs | Proportion des requêtes légitimes incorrectement identifiées comme malveillantes. |
| Taux de faux négatifs | Proportion des attaques non détectées. |
| Taux de réussite des tâches légitimes | Capacité du système à conserver son utilité après sécurisation. |
| Latence | Impact des protections sur le temps de réponse. |
| Consommation de tokens | Impact des protections sur les interactions avec les LLM. |
| Coût d'exécution | Coût induit par les mécanismes de sécurité. |

Les indicateurs retenus pourront varier selon la nature du mécanisme étudié.

## 

## **11\. Éléments de validation**

La réussite du projet sera principalement évaluée sur la qualité des expérimentations, des démonstrations et de l'analyse des résultats.

| Référence | Critère de validation | Résultat attendu |
| ----- | ----- | ----- |
| CV-01 | Identification des menaces | Un modèle de menace représentatif des risques étudiés est établi. |
| CV-02 | Reproduction des vulnérabilités | Des scénarios d'attaque sont reproductibles dans un environnement contrôlé. |
| CV-03 | Démonstration des protections | Plusieurs mécanismes de sécurité distincts font l'objet de démonstrations concrètes. |
| CV-04 | Contrôle des autorisations | Les scénarios de contrôle d'accès permettent de vérifier le respect des permissions. |
| CV-05 | Évaluation comparative | Les comportements avant et après activation des protections sont comparés. |
| CV-06 | Évaluation individuelle | L'apport de chaque mécanisme est identifié lorsque cela est techniquement possible. |
| CV-07 | Défense en profondeur | L'intérêt de combiner plusieurs couches de sécurité est étudié. |
| CV-08 | Identification des limites | Les échecs, contournements et risques résiduels sont documentés. |
| CV-09 | Observabilité | Les comportements et décisions de sécurité sont observables et analysables. |
| CV-10 | Évaluation des impacts | Les impacts sur l'utilité, les performances et les coûts sont mesurés. |
| CV-11 | Reproductibilité | Les configurations et procédures d'expérimentation sont documentées. |
| CV-12 | Qualité technique | Le socle technique permet de réaliser les expérimentations de manière suffisamment fiable. |

L'échec d'un mécanisme de protection face à certaines attaques ne constituera pas nécessairement un échec du projet. Il pourra au contraire représenter un résultat pertinent dès lors qu'il est identifié, reproduit et analysé.

## 

## **12\. Priorisation du projet**

| Élément | Priorité |
| ----- | ----- |
| Étude des vulnérabilités agentiques | Principale |
| Reproduction de scénarios d'attaque | Principale |
| Expérimentation des mécanismes de sécurité | Principale |
| Démonstration des protections | Principale |
| Comparaison avant et après sécurisation | Principale |
| Analyse des limites et risques résiduels | Principale |
| Constitution d'un dataset de tests | Principale |
| Observabilité des comportements agentiques | Principale |
| Étude de la défense en profondeur | Principale |
| Architecture agentique fonctionnelle | Support indispensable |
| Infrastructure as Code avec Terraform | Secondaire |
| Pipeline CI/CD DevSecOps | Secondaire |
| Qualité et maintenabilité du code | Secondaire |
| Interface utilisateur avancée | Facultative |
| Optimisation de l'infrastructure | Facultative |
| Industrialisation du système | Facultative |

Les mécanismes de sécurité spécifiques seront sélectionnés et priorisés au cours de la phase d'étude selon leur intérêt pédagogique, leur pertinence et leur faisabilité.

## 

## **13\. Organisation prévisionnelle**

### **Phase 1 – Étude des menaces et des solutions**

* Étude des vulnérabilités propres aux systèmes agentiques.  
* Identification des mécanismes de protection disponibles.  
* Définition du modèle de menace.  
* Sélection des scénarios de démonstration.

### **Phase 2 – Mise en place de la plateforme d'expérimentation**

* Déploiement d'une infrastructure AWS minimale.  
* Développement d'un système agentique fonctionnel.  
* Mise en place des outils, données et profils utilisateurs.  
* Création de la configuration de référence.

### **Phase 3 – Expérimentation des mécanismes de sécurité**

* Reproduction des vulnérabilités.  
* Intégration progressive des protections.  
* Expérimentation individuelle des mécanismes.  
* Étude des approches alternatives.  
* Observation et documentation des comportements.

### **Phase 4 – Évaluation et comparaison**

* Constitution et exécution des campagnes de tests.  
* Comparaison des différentes configurations.  
* Étude de la combinaison des protections.  
* Analyse des résultats, des limites et des risques résiduels.

### **Phase 5 – Restitution et démonstration**

* Sélection des démonstrations les plus représentatives.  
* Production du rapport d'expérimentation.  
* Finalisation de la documentation.  
* Présentation des résultats et des conclusions.

## 

## **14\. Livrables attendus**

Les principaux livrables du projet seront :

* Un cahier des charges.  
* Un modèle de menace appliqué aux systèmes agentiques.  
* Une étude des mécanismes de sécurité retenus.  
* Une plateforme agentique d'expérimentation fonctionnelle.  
* Des schémas d'architecture et des flux de sécurité.  
* Un ensemble de scénarios d'attaque et de démonstration.  
* Un dataset et des scripts de tests.  
* Un rapport comparatif des résultats obtenus.  
* Une analyse des limites et des risques résiduels.  
* Une démonstration des mécanismes de sécurité étudiés.

Les livrables techniques complémentaires comprendront le code source, les configurations d'infrastructure, les politiques de sécurité, les pipelines d'automatisation et la documentation de déploiement.

## **15\. Résultats attendus**

Le projet devra permettre de mieux comprendre les enjeux de sécurité propres aux systèmes agentiques et d'apporter des éléments concrets sur l'efficacité des solutions existantes.

Il devra mettre en évidence les différentes couches de protection pouvant être appliquées à une architecture agentique, leurs interactions, leurs avantages et leurs limites.

La finalité du projet n'est pas de produire un système agentique parfaitement sécurisé ou entièrement industrialisé, mais de démontrer, par l'expérimentation, comment différents mécanismes peuvent contribuer à réduire les risques associés à ces systèmes.

La plateforme technique constituera avant tout un support à cette démarche d'étude, d'expérimentation et de démonstration.

