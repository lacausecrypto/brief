# Changelog

## Usage Claude 1.6.0 · Quota par projet, Opus 5.6 · 2026-12-25

- **Onglet « Quota » (⌘6)** : la part de la limite hebdomadaire monte vers 100 % et retombe à zéro à chaque reset, par modèle. En dessous, tous les projets, même minimes, semaine par semaine (12 au plus), triables par colonne.
- **% du quota hebdomadaire** par projet (tableau, infobulles, popover) et par session. Il vient des relevés réels : la hausse entre deux relevés est répartie au prorata du coût. Sans relevé, c'est une estimation marquée « ≈ » ou en pointillé.
- **Onglet Projets** : « Voir les N projets » déplie la treemap et le tableau au-delà des cinq premiers.
- Chaque relevé de quota est désormais conservé, et ceux de Claude Desktop sont importés. Les projets exclus de l'analyse restent comptés dans le quota, sur une ligne à part.
- **Tarifs d'Opus 5.6 et de Sonnet 5.6** (identiques aux 5.5). Sans eux, leurs appels étaient comptés à 0 $ et le coût du jour restait figé.
- Les appels déjà scannés sans tarif sont tarifés en place au scan suivant, sans re-scan complet : l'historique des transcripts purgés par Claude Code est conservé.
- **Quota en direct** : ↻, ⌘R et « Rafraîchir maintenant » demandent un relevé neuf à Claude Code (`claude -p "/usage"`, environ 3 s, aucun token consommé). Le scan automatique le fait aussi quand le relevé a plus d'une heure, au plus une fois par heure. L'app ne lit aucun identifiant, et un échec s'affiche sans bloquer le calcul des coûts.
- **Quota 5 h / 7 j** : les relevés de Claude Desktop sont lus aussi, car Claude Code peut laisser son cache figé plusieurs jours. Un relevé de plus d'une heure affiche son âge à la place de l'heure de reset, et une fenêtre forcément terminée disparaît.

## Brief 1.4.0 · Usage Claude 1.5.1 · Plus de bleu · 2026-12-13

- **Brief passe à l'encre neutre** (blanc en sombre, noir en clair) : filtre actif de la bibliothèque, étincelles, pastilles de projet, blocs « Critères » et « À trancher », boutons « Copier », « Réparer… » et « Enregistrer ». Il ne reste aucun #64d2ff.
- **Assistants de configuration** (Brief et Usage Claude) : coches, puces automatiques, bouton principal et case « facturation API » à l'encre. Le champ « Code affiché » perd l'anneau de focus bleu du système au profit d'un contour neutre.
- La sélection de texte suit toujours la couleur de surbrillance choisie dans macOS.
- GIF de démo refaits ; palette à 96 couleurs pour rester sous 6 Mo.

## Usage Claude 1.5.0 · Popover densifié · 2026-12-13

- **La prévision remplace le cumul dans le popover** : même graphe et même médiane que l'onglet Prévision, budget en pointillé, et un clic ouvre le détail. À côté, la fin de période prévue et sa fourchette à 80 %, le réel et l'attendu à ce jour, l'écart au plan, le rythme actuel et le reste du budget. Le pointillé ne dépasse plus le chiffre annoncé par la légende.
- **Six chiffres en tête** (coût, aujourd'hui, rythme récent, sessions, cache lu, contexte par appel), animés quand ils changent, avec le quota 7 j et le bouton ↻ sur la ligne des filtres.
- **Répartition en anneaux** (modèles et types de tokens) à côté du coût par modèle, dont le graphe commence au début de l'historique. Cinq projets dans « Où ».
- **Les trois sessions les plus coûteuses** : un clic copie la commande `claude --resume`.
- Le popover passe à 640 pt de large. `--demo-popover` accepte `--budget N`.

## Usage Claude 1.4.0 · Prévision · 2026-12-13

- **Onglet « Prévision » (⌘2)** : le cumul réel jusqu'à la fin de la période calendaire (journée en pas horaire, semaine, mois, trimestre), avec en regard la trajectoire attendue en début de période, la médiane prévue et une fourchette à 80 %. Le modèle combine un rythme pondéré (demi-vie 7 j), le profil des jours de la semaine et 2 000 tirages par blocs de 7 jours, à graine fixe : deux rafraîchissements donnent le même chiffre.
- **Indicateurs** : fin prévue et fourchette, réel et attendu à ce jour, écart au plan, rythme actuel. Un **budget mensuel en $**, facultatif et partagé avec le widget, donne le reste, les $/jour possibles, le risque de dépassement et sa date.
- **Rejeu à 7 jours** : chaque prévision passée est refaite avec les seules données de son jour, puis confrontée au réel (erreur moyenne, part dans la fourchette, biais). Un second graphe montre la **convergence** de la fin prévue.
- **Quotas 5 h / 7 j projetés** jusqu'au reset, avec l'heure du franchissement de 100 % (en « Tout », sans filtre).
- **Rafraîchissement** : la fenêtre Analyse surveille les transcripts (FSEvents, 10 s) tant qu'elle est ouverte. Le bouton ↻ ou ⌘R force le recalcul, et l'heure du dernier calcul est affichée.
- **Alertes (désactivées par défaut)** : une notification par mois budgétaire ou fenêtre de quota en cas de dépassement constaté ou projeté. Le montant de la barre des menus passe en jaune ou en rouge.
- Vue d'ensemble, popover et widget : la légende du cumul annonce la fin de mois prévue, et le pointillé suit la même médiane.
- **Fenêtre Analyse refondue** :
  - en tête, une bande de huit chiffres et le quota en ligne ;
  - Vue d'ensemble : répartition du coût en anneaux, tendance sur 8 semaines, rythme par heure et par jour ;
  - Sessions : distribution, concentration et chronologie ;
  - Cache : cascade de l'effet du cache, économie nette, taux de cache, volume face au prix ;
  - Projets : treemap, tableau et part principal/subagents.
- `--demo-analysis forecast` et `--budget N` pour les captures.

## Brief 1.3.0 · Usage Claude 1.3.0 · Encre neutre · 2026-12-11

- **Plus de bleu dans les widgets ni dans le popover de la barre des menus** : l'accent `#64d2ff` et la série Opus passent en encre neutre (blanc en mode sombre, noir ou anthracite en mode clair). Opus reste distinct du gris d'« Autres ». Jaune, rouge et les autres modèles gardent leurs couleurs. La fenêtre Analyse garde son accent.
- **Widget Brief** : les prompts ne s'affichent plus en lien bleu centré mais en texte aligné à gauche, séparés par un filet. Le widget montre autant de prompts entiers que sa hauteur en tient (jusqu'à 8 en grand), et le petit format affiche une ligne de plus.
- **Widget Usage Claude** : les dates du format moyen ne se chevauchent plus, les graduations perdent leurs décimales inutiles (« 50 $ » au lieu de « 50,0 $ », dans l'app aussi), et le grand format donne sa hauteur libre au graphe des modèles.
- `--demo-widget` pour Brief, `--demo-popover` pour Usage Claude et `--light` sur les deux, pour capturer les rendus.

## Brief 1.2.0 · Orbe de réflexion · 2026-12-10

- **Orbe animée pendant la réflexion** : dans la barre de saisie, l'icône ✦ qui pulsait laisse place à une orbe en pointillés le temps de la réponse. Elle module un contour (cercle → triangle → carré) pendant que Brief structure l'idée, puis passe en ruban ondulant quand le prompt s'écrit. Encre claire ou sombre selon l'apparence du système ; une image fixe si « Réduire les animations » est activé.
- L'orbe vient de [thinking-orbs](https://libraries.dev/orbs.html) (MIT), dans son portage SwiftUI officiel copié dans `Sources/Vendor/ThinkingOrbsKit` à un SHA épinglé : ni dépendance SwiftPM, ni Metal, ni réseau.

## Usage Claude 1.2.1 · Quota sans statusline · 2026-12-10

- **Le quota s'affiche aussi depuis l'extension VS Code** : Usage Claude lit le cache que Claude Code tient à jour dans `~/.claude.json`. Avant, seul le CLI en terminal transmettait le quota (via la statusline), et le widget restait sans quota pour qui travaille dans l'éditeur.
- Statusline et cache peuvent coexister : la valeur la plus récente gagne.
- L'assistant ne propose plus d'« Activer » la statusline quand le quota est déjà lisible ; `--setup check` indique `cache=true|false`.

## Usage Claude 1.2.0 · Quota dans le widget · 2026-12-10

- **Quota 5 h / 7 j dans chaque format du widget** : barres sous le montant du jour (petit), ligne sous le graphe à la place du cache lu (moyen), deux lignes sous l'en-tête avec l'heure du reset (grand), ligne pleine largeur (très grand). Sans quota branché, chaque format garde sa mise en page.
- **Repère de rythme** : un trait sur chaque barre marque le temps écoulé de la fenêtre ; une barre qui le dépasse consomme plus vite que le temps ne passe.
- **Seuils** : la barre et le pourcentage passent en jaune à 75 %, en rouge à 90 %.
- La fenêtre de 7 j affiche le jour et l'heure du reset, plus seulement l'heure.

## Usage Claude 1.1.0 · Assistant de configuration · 2026-12-10

- **Assistant de premier lancement** : une fenêtre courte, sans rien à installer ni à connecter. Elle copie l'app dans Applications si elle tourne depuis l'image disque, indique si un historique de Claude Code existe (rien n'est envoyé), guide la pose du widget et le détecte dès qu'il est posé. Rouvrable par clic droit sur l'icône → Assistant de configuration….
- **Quota 5 h / 7 j en un clic (facultatif)** : « Activer » branche sur la statusline de Claude Code un script qui écrit `~/.claude/state/rate-limits.json` et relaie la statusline existante, toujours affichée. `settings.json` est sauvegardé avant, « Retirer » restaure l'original à l'identique. Une statusline qui écrit déjà ce fichier est détectée et laissée telle quelle.
- **Ouverture à la session** enregistrée seulement une fois l'app hors de l'image disque.
- `--setup check|quota-on|quota-off|move`, `--demo-setup move|start|empty|done`.
- Brief et Usage Claude partagent désormais le socle de l'assistant (copie dans Applications, relance, guide et détection du widget).

## Brief 1.1.0 · Assistant de configuration · 2026-12-10

- **Assistant de premier lancement** : un bouton « Configurer » mène d'une installation neuve à un widget qui affiche un vrai prompt, sans terminal ni fichier à éditer. Il copie Brief dans Applications si besoin (image disque, volume en lecture seule) et relance, installe Claude Code par l'installeur officiel ou le met à jour, ouvre la connexion dans le navigateur (code manuel en secours, facturation API en option), fait un premier essai Haiku enregistré dans la bibliothèque, puis détecte le widget posé et signale les widgets masqués sur le bureau.
- **Réglages sans question** : ouverture à la session, raccourci global (premier préréglage libre), import de l'historique ; collage direct (Accessibilité) proposé comme facultatif.
- **« Réparer… »** : une erreur de connexion de Claude Code (non connecté, jeton expiré, clé invalide) n'est plus un message brut ; le panneau rouvre l'assistant.
- **CLI trouvé depuis le Finder** : la recherche de `claude` lit aussi `.zshrc` (shell interactif) puis les emplacements connus (`~/.local/bin`, Homebrew, npm, bun, volta). Avant, un CLI installé par npm dans un PATH ajouté au `.zshrc` restait introuvable quand Brief était lancé hors terminal.
- **Import sans historique** : un Mac sans `~/.claude/projects` importe zéro prompt au lieu d'afficher une erreur.
- `--setup check|install|login|trial|move`, `--demo-setup <état>`, variables `BRIEF_HOME` et `BRIEF_APPLICATIONS_DIR`.
- Utilisateurs existants : l'assistant ne s'ouvre que si Claude Code n'est pas prêt.

## Docs · 2026-12-10

- **GIF de démo en français et en anglais** : `docs/demo-fr.gif` dans la partie française du README, `docs/demo-en.gif` dans la partie anglaise (`demo/make-gif.sh [en|fr]`).

## 1.0.0 · Brief et Usage Claude · 2026-12-10

Première version stable : les deux apps passent en 1.0.0.

- **Français et anglais** : les deux apps, leurs menus et leurs widgets suivent la langue du Mac (anglais pour toute autre langue). Nombres et dates selon la locale.
- **Prompt système modifiable** (Brief → Prompt système…) : une version par langue, « Rétablir le défaut » ; le format de sortie reste fixe.
- **Coller dans les champs** : ⌘V, ⌘C, ⌘X, ⌘A, ⌘Z fonctionnent dans le champ d'idée et la recherche (menu Édition invisible).
- **Licence MIT.**
- GIF de démo refait avec l'interface en anglais ; `scripts/demo-data.ts --lang en|fr`.

## Publication · 2026-12-10

- **Signature hors du dépôt** : Team ID et préfixe de bundle dans `Config/Local.xcconfig` (ignoré par git, modèle `Local.xcconfig.example`) ; les App Groups sont dérivés au build et lus dans l'Info.plist.
- **Projets exclus configurables** : `usage.excludedProjects` dans les réglages de l'App Group remplace la liste codée en dur.
- **Données de démo** : `scripts/demo-data.ts` génère 180 jours de transcripts fictifs ; `CLAUDE_CONFIG_DIR`, `USAGE_DATA_DIR` et `BRIEF_DATA_DIR` redirigent les apps vers un dossier.
- **GIF de démo** (`docs/demo.gif`, projet Remotion dans `demo/`) et README bilingue FR/EN.

## Usage Claude 0.1.0 · 2026-12-10

Première version, app distincte de Brief (bundle, App Group, base et widget propres).

- **App de barre des menus** : coût du jour à côté de l'icône ; clic = popover résumé, clic droit = Analyse complète, rafraîchir, ouverture de session, quitter. Scan au lancement puis toutes les 5 min.
- **Widget « Usage Claude »** en quatre tailles :
  - **petit** : coût du jour, anneau comparé à la moyenne des 7 derniers jours, courbe des 24 h ;
  - **moyen** : chiffres clés et coût par modèle ;
  - **grand** : en plus, la heatmap, le top des projets et le contexte relu par appel avec les seuils 220k / 250k ;
  - **très grand** : en plus, un flux projet → modèle → type de token, et le cumul avec sa projection.
- **Graphes en cartes** : chaque module sur un fond ghost au radius 12.
- **Boutons dans le widget** : période (24 h / 7 j / 30 j / 90 j / 180 j) et Tout / Humain. Au-delà de 7 j, 30 tranches de 1, 3 ou 6 jours coupées à minuit local, changement d'heure compris.
- **Popover résumé (`usageclaude://open`)** : chiffres clés, cumul, coût par modèle, où et quand, avec survol ; bouton « Analyse complète ».
- **Fenêtre Analyse (`usageclaude://analyse`)** : verre redimensionnable, 4 onglets (`⌘1` à `⌘4`), ouverte en moins de 100 ms sur 180 j.
  - 8 nouveaux graphes : cumul et projection, mix des modèles, calendrier de 26 semaines, nuage des sessions, coût par appel (médiane et 90ᵉ centile), coût par type de token, économie nette du cache, thread principal vs subagents ; plus le taux de cache.
  - Survol sur chaque graphe : infobulle avec un chiffre absent au repos, élément mis en évidence, ligne synchronisée entre graphes temporels.
  - Filtre croisé par projet, modèle ou jour : tous les graphes et KPI suivent, pastilles en en-tête, `Échap` pour effacer.
  - Un clic sur une session copie `claude --resume <id>`.
- **Agrégateur natif** :
  - scan incrémental des transcripts ;
  - dédoublonnage `message.id + requestId` ;
  - tarifs Anthropic (palier Haiku long, TTL du cache, mode fast) ;
  - totaux égaux à ccusage à 0,15 % près, sans Node ni télémétrie ;
  - modèle sans tarif signalé dans le widget ;
  - historique conservé au-delà de la purge des transcripts.
- **Périmètre** : pas de variation affichée quand l'historique ne couvre pas la période précédente.
- **Quota 5 h / 7 j** affiché quand la statusline l'a écrit.
- **Mode CLI** `--usage [jours] [--human]` (avec le temps du rapport 180 j), `--demo-widget` et `--demo-analysis` pour les captures.
- **Règles de scan v3** : colonne `ctx_over` (appels au-delà de 220k de contexte). Le passage en v3 rescanne une fois tous les transcripts (environ 10 s).

## Brief 0.2.0 · 2026-12-10

- **Widget Brief** : le message vide ne cite plus un raccourci figé.
- **Import** : les balises `<pasted_content>` sont retirées des prompts importés.

## Brief 0.1.0 · 2026-12-10

Première version.

- Panneau Liquid Glass non activant, ouvert par `⌃⌥Espace` (4 raccourcis au choix), au-dessus de n'importe quelle app.
- Optimisation en streaming via le CLI `claude` : Sonnet (`⌘↩`) ou Haiku (`⌥⌘↩`). Sortie en trois blocs : prompt, critères d'acceptation, questions à trancher. Le prompt système reprend ton vocabulaire et tes favoris comme exemples. Watchdog de 60 s, erreurs affichées.
- `↩` copie, `⌥↩` colle dans l'app précédente (Accessibilité ; sans permission, copie + toast explicatif).
- Bibliothèque SQLite locale : FTS5, favoris, tags `#mot`, filtres, dates relatives.
- Import idempotent des prompts humains depuis les transcripts Claude Code, tagués par projet.
- Widget de bureau (petit, moyen, grand) : favoris ou récents, clic = copie via `brief://copy?id=`.
- Disposition unique « barre » (Spotlight) : une plaque de verre de 620 px qui se déplie vers le bas.
- Ouverture à la connexion (`SMAppService`), icône d'app, modes CLI `--import`, `--optimize`, `--demo`.
