<p align="center"><img src="docs/icon.png" width="96" alt="Brief"></p>

<h1 align="center">Brief · Usage Claude</h1>

<p align="center">
  <strong>macOS only</strong> · macOS 27+ · SwiftUI · Liquid Glass · local-first<br>
  <a href="#français">Français</a> · <a href="#english">English</a>
</p>

> [!IMPORTANT]
> **Disponible uniquement sur macOS (27 ou plus récent).** Aucune version Windows, Linux ou web n'est prévue.
> **Available on macOS only (27 or later).** No Windows, Linux or web version is planned.

---

## Français

<p align="center"><img src="docs/demo-fr.gif" width="960" alt="Démo de Brief et Usage Claude, interface en français"></p>

Deux apps de barre des menus indépendantes, chacune avec son widget de bureau, pour qui travaille avec [Claude Code](https://claude.com/claude-code) :

- **Brief** : tu tapes une idée brute, Brief la réécrit en demande prête à coller (prompt, critères d'acceptation, questions à trancher) et garde tous tes prompts dans une bibliothèque locale.
- **Usage Claude** : où partent tes tokens Claude Code, en équivalent API, avec une fenêtre d'analyse et un widget.

Elles ne partagent ni processus, ni App Group, ni base : chacune s'installe, se lance et se quitte seule. L'interface est en français ou en anglais selon la langue du Mac (modifiable par app : Réglages Système → Général → Langue et région → Applications).

### Brief

| Touche | Action |
|---|---|
| `⌃⌥Espace` | Ouvre/ferme le panneau (modifiable : menu Brief → Raccourci) |
| `⌘↩` | Optimise avec Sonnet, en streaming |
| `⌥⌘↩` | Optimise avec Haiku (rapide) |
| `↩` | Copie le résultat et ferme |
| `⌥↩` | Colle dans l'app précédente (demande la permission Accessibilité) |
| `⌘D` | Favori |
| `⌘L` | Bibliothèque |
| `⌘N` | Nouvelle idée |
| `Échap` | Annule la génération, sinon quitte la bibliothèque, sinon ferme |

- **Optimisation** via le CLI `claude` déjà connecté sur ta machine : aucune clé API à fournir.
- **Prompt système modifiable** : menu Brief → Prompt système…, une version par langue, « Rétablir le défaut » pour revenir à celle livrée. Le format de sortie (prompt, critères, questions) et jusqu'à 3 favoris comme exemples sont ajoutés automatiquement. Les défauts sont dans [`Sources/Core/Optimizer.swift`](Sources/Core/Optimizer.swift).
- **Bibliothèque** : recherche plein texte (FTS5), filtres Tout · Favoris · Brief · Importés, tags `#mot` extraits du texte.
- **Widget** (petit, moyen, grand) : favoris, sinon récents. Un clic copie le prompt.
- **Import** : au premier lancement, Brief importe les prompts tapés à la main depuis `~/.claude/projects/**/*.jsonl` (sessions automatisées exclues, import idempotent).

### Usage Claude

L'icône de la barre des menus affiche le coût du jour. Clic : popover résumé (chiffres clés, cumul, coût par modèle, où, quand). Clic droit : Analyse complète, rafraîchir, ouverture de session, quitter.

**Fenêtre Analyse** (`usageclaude://analyse`), six onglets `⌘1` à `⌘6` :

| Onglet | Graphes |
|---|---|
| Vue d'ensemble | cumul et projection, mix des modèles, coût par modèle, calendrier de 26 semaines, heatmap heure × jour, contexte par appel |
| Prévision | fin de période prévue et fourchette à 80 %, rejeu à 7 jours, quotas 5 h et 7 j projetés jusqu'au reset |
| Sessions | nuage appels × coût, coût par appel (médiane et 90ᵉ centile), sessions les plus chères |
| Cache et tokens | coût par type de token, économie nette du cache, taux de cache |
| Projets | coût par projet et modèle, thread principal vs subagents, flux projet → modèle → type de token ; « Voir les N projets » déplie la liste complète |
| Quota | % de la limite hebdomadaire, de 0 à 100 % puis remise à zéro à chaque reset ; tableau de tous les projets, semaine par semaine |

- **% du quota** : Anthropic ne publie que le pourcentage de l'instant. L'app garde chaque relevé et répartit la hausse entre deux relevés au prorata du coût. Sans relevé, la part est estimée d'après les semaines relevées et marquée « ≈ » ou en pointillé.
- **Survol** : chaque graphe a une infobulle, et une ligne verticale suit le même instant dans les autres graphes temporels.
- **Filtre croisé** : un clic sur un projet, un modèle ou un jour filtre tous les graphes ; `Échap` efface.
- **Clic sur une session** : `claude --resume <id>` copié.
- **Widget** (petit à très grand) : périodes 24 h / 7 j / 30 j / 90 j / 180 j, Tout / Humain. Quota 5 h / 7 j dans chaque format quand il est branché, avec un repère du temps écoulé de la fenêtre (jaune à 75 %, rouge à 90 %).

**Calcul** : scan incrémental de `~/.claude/projects/**/*.jsonl` au lancement puis toutes les 5 min (seuls les octets nouveaux sont relus), agrégé par heure × session × modèle dans SQLite. Coût en équivalent API aux tarifs Anthropic (palier Haiku long, écriture de cache 5 min ×1,25 / 1 h ×2, mode fast ×2), dédoublonnage `message.id + requestId` comme [ccusage](https://github.com/ryoppippi/ccusage), avec qui les totaux journaliers concordent à 0,15 % près. Un modèle sans tarif est signalé, jamais compté à 0 $. Les agrégats restent quand Claude Code purge ses transcripts.

**Quota 5 h / 7 j** : lu dans le cache que Claude Code tient à jour dans `~/.claude.json` (CLI comme extension d'éditeur), rien à brancher. ↻ (ou ⌘R) demande un relevé neuf au CLI avec `claude -p "/usage"`, sans consommer de token ; le scan automatique fait de même quand le relevé a plus d'une heure. En complément, facultatif : le bouton « Activer » de l'assistant branche sur la statusline du CLI un petit script (`usage-claude-statusline.sh`, sh et `plutil` seulement) qui écrit `~/.claude/state/rate-limits.json` puis relaie ta statusline actuelle, toujours affichée. `settings.json` est sauvegardé avant (`settings.json.usage-claude.bak`) et « Retirer » remet la statusline d'origine à l'identique. Si ta statusline écrit déjà ce fichier, Usage Claude le lit sans rien toucher. Les relevés de Claude Desktop (`plan-usage-history.json`) sont lus aussi, pour la même organisation. Le relevé le plus récent gagne ; passé une heure, son âge s'affiche à la place de l'heure de reset.

**Exclure des projets** de l'analyse (sous-chaînes du dossier de projet) :

```sh
G="<TEAM_ID>.<BUNDLE_ID_PREFIX>.usageclaude"
defaults write "$HOME/Library/Group Containers/$G/Library/Preferences/$G" usage.excludedProjects -array mon-projet
```

### Installation

Pas de binaire signé distribué : on compile depuis les sources.

Prérequis : macOS 27+, Xcode 27 avec un compte Apple Development connecté, [`xcodegen`](https://github.com/yonaskolb/XcodeGen). Claude Code n'a pas besoin d'être installé : l'assistant de Brief s'en charge.

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig   # renseigne ton Team ID et ton préfixe de bundle
xcodegen generate
for s in Brief UsageClaude; do
  xcodebuild build -project Brief.xcodeproj -scheme $s -configuration Release \
    -destination 'platform=macOS' -derivedDataPath build/dd -allowProvisioningUpdates
done
cp -R build/dd/Build/Products/Release/{Brief,"Usage Claude"}.app /Applications/
open /Applications/Brief.app "/Applications/Usage Claude.app"
```

Widgets : clic droit sur le bureau → Modifier les widgets → Brief / Usage Claude.

**Premier lancement de Brief** : l'assistant de configuration s'ouvre tant que Claude Code n'est pas prêt (menu Brief → Assistant de configuration… pour le rouvrir). Le bouton « Configurer » enchaîne :

1. copie dans Applications si Brief tourne depuis l'image disque ou un volume en lecture seule, puis relance ;
2. installation de Claude Code par l'installeur officiel (`claude.ai/install.sh`, dans `~/.local/bin`, sans toucher à tes fichiers shell), ou mise à jour s'il est trop ancien ;
3. connexion : la page s'ouvre dans le navigateur, Brief reprend dès qu'elle aboutit (champ de code en secours, case « facturation API ») ;
4. premier essai avec Haiku, enregistré dans la bibliothèque pour que le widget ait un prompt à afficher ;
5. widget : détecté dès qu'il est posé sur le bureau, avec un avertissement si les widgets y sont masqués.

L'ouverture à la session, le raccourci global (premier préréglage libre) et l'import de l'historique sont réglés sans question. Le collage direct (Accessibilité) reste facultatif. Si Claude Code se déconnecte plus tard, le panneau propose « Réparer… ».

**Premier lancement d'Usage Claude** : rien à installer ni à connecter, l'assistant est court (clic droit sur l'icône → Assistant de configuration… pour le rouvrir). Il copie l'app dans Applications si besoin, indique si un historique de Claude Code existe, guide la pose du widget (détecté dès qu'il est posé) et propose le quota 5 h / 7 j en option. L'ouverture à la session est enregistrée une fois l'app hors de l'image disque.

Tests (logique métier : parseurs, prompt système, store, import, tarifs, scan incrémental, rapport) :

```sh
xcodebuild test -project Brief.xcodeproj -scheme Brief -destination 'platform=macOS' \
  -derivedDataPath build/dd -allowProvisioningUpdates
```

### Modes CLI

```sh
B=/Applications/Brief.app/Contents/MacOS/Brief
$B --import                    # importe les transcripts : found=… added=…
$B --optimize "idée" [--fast]  # résultat sur stdout, timings sur stderr
$B --demo idle|thinking|result|library --at x,y
$B --setup check               # état : cli=… loggedIn=… location=… widgets=… hiddenOnDesktop=…
$B --setup install|login|trial|move   # une étape de l'assistant, sans fenêtre
$B --demo-setup start|install|login|trial|widget|done --at x,y
$B --demo-widget small|medium|large --at x,y [--light]

U="/Applications/Usage Claude.app/Contents/MacOS/Usage Claude"
"$U" --usage [jours] [--human]   # scan, puis coût et tokens par jour (comparable à ccusage)
"$U" --demo-widget small|medium|large|xl --period day|week|month|quarter|half --at x,y [--light]
"$U" --demo-popover --period … [--project p] --at x,y [--light]   # popover de la barre des menus
"$U" --demo-analysis overview|forecast|sessions|cache|projects|quota --period … [--project p] [--all-projects] --at x,y
"$U" --setup check               # état : location=… transcripts=… quota=absent|existing|ours cache=true|false widgets=…
"$U" --setup quota-on|quota-off|move   # écrit dans la config Claude Code : CLAUDE_CONFIG_DIR=<dossier> pour essayer
"$U" --demo-setup move|start|empty|done --at x,y
```

**Données de démo** : `bun scripts/demo-data.ts <dossier>` génère 180 jours de transcripts fictifs. Les variables `CLAUDE_CONFIG_DIR`, `USAGE_DATA_DIR` et `BRIEF_DATA_DIR` redirigent les apps vers ce dossier, sans toucher à tes vraies données. Pour l'assistant, `BRIEF_HOME` remplace le dossier personnel (sonde et installation de Claude Code) et `BRIEF_APPLICATIONS_DIR` la destination de la copie. Le GIF se refait avec [`demo/`](demo/) (Remotion).

### Confidentialité

- Tout reste local : `brief.sqlite` et `usage.sqlite` (SQLite WAL) dans `~/Library/Group Containers/<App Group>/`.
- Usage Claude ne fait que lire les transcripts. Seuls les appels au CLI `claude` sortent de la machine : les demandes de Brief et, pour Usage Claude, la commande `/usage` qui relève le quota. Tous se font sans outils, sans MCP, sans réglages ni persistance de session, depuis un dossier neutre pour ne charger aucun `CLAUDE.md` de projet.
- L'assistant télécharge l'installeur officiel de Claude Code depuis `claude.ai` seulement si le CLI est absent.
- Usage Claude n'écrit dans la config de Claude Code (`settings.json`, statusline) que sur un clic « Activer », et le script ajouté ne fait qu'écrire un fichier local.
- Ni serveur, ni télémétrie, ni analytics.

---

## English

<p align="center"><img src="docs/demo-en.gif" width="960" alt="Brief and Usage Claude demo, English UI"></p>

Two independent macOS menu bar apps, each with its own desktop widget, for people who work with [Claude Code](https://claude.com/claude-code):

- **Brief**: type a raw idea, Brief rewrites it into a ready-to-paste request (prompt, acceptance criteria, open questions) and keeps every prompt in a local library.
- **Usage Claude**: where your Claude Code tokens go, priced at API rates, with an analysis window and a widget.

They share no process, App Group or database: each one installs, launches and quits on its own. The UI follows your Mac's language, English or French (per-app override: System Settings → General → Language & Region → Applications).

### Brief

| Key | Action |
|---|---|
| `⌃⌥Space` | Toggle the panel (configurable: Brief menu → Shortcut) |
| `⌘↩` | Optimize with Sonnet, streamed |
| `⌥⌘↩` | Optimize with Haiku (fast) |
| `↩` | Copy the result and close |
| `⌥↩` | Paste into the previous app (asks for Accessibility permission) |
| `⌘D` | Favorite |
| `⌘L` | Library |
| `⌘N` | New idea |
| `Esc` | Cancel generation, else leave the library, else close |

- **Optimization** runs through the `claude` CLI already signed in on your Mac: no API key to provide.
- **Editable system prompt**: Brief menu → System prompt…, one version per language, "Restore default" to go back to the shipped one. The output format (prompt, criteria, questions) and up to 3 favorites as examples are appended automatically. Defaults live in [`Sources/Core/Optimizer.swift`](Sources/Core/Optimizer.swift).
- **Library**: full-text search (FTS5), All · Favorites · Brief · Imported filters, `#word` tags pulled from the text.
- **Widget** (small, medium, large): favorites, else recent prompts. One click copies a prompt.
- **Import**: on first launch, Brief imports the prompts you typed by hand from `~/.claude/projects/**/*.jsonl` (automated sessions skipped, idempotent).

### Usage Claude

The menu bar item shows today's cost. Click: summary popover (key figures, running total, cost per model, where, when). Right-click: full analysis, refresh, launch at login, quit.

**Analysis window** (`usageclaude://analyse`), six tabs `⌘1` to `⌘6`:

| Tab | Charts |
|---|---|
| Overview | running total and projection, model mix, cost per model, 26-week calendar, hour × weekday heatmap, context per call |
| Forecast | projected end of period with an 80% range, 7-day backtest, 5 h and 7 d quotas projected to their reset |
| Sessions | calls × cost scatter, cost per call (median and p90), most expensive sessions |
| Cache & tokens | cost per token type, net cache savings, cache hit rate |
| Projects | cost per project and model, main thread vs subagents, project → model → token type flow; “Show all N projects” expands the full list |
| Quota | % of the weekly limit, from 0 to 100% and back to zero at each reset; table of every project, week by week |

- **Quota %**: Anthropic only publishes the current percentage. The app keeps every reading and splits the rise between two readings in proportion to cost. Without a reading, the share is estimated from the weeks that have one, and marked “≈” or dashed.
- **Hover**: every chart has a tooltip, and a vertical rule follows the same instant across time charts.
- **Cross-filter**: click a project, model or day to filter every chart; `Esc` clears.
- **Click a session**: copies `claude --resume <id>`.
- **Widget** (small to extra large): 24 h / 7 d / 30 d / 90 d / 180 d periods, All / Human. 5 h / 7 d quota in every size when it's hooked up, with a mark for the time elapsed in the window (yellow at 75%, red at 90%).

**How it counts**: incremental scan of `~/.claude/projects/**/*.jsonl` at launch and every 5 min (only new bytes are read), aggregated per hour × session × model in SQLite. Cost is the API-equivalent at Anthropic rates (long Haiku tier, cache writes 5 min ×1.25 / 1 h ×2, fast mode ×2), deduplicated on `message.id + requestId` like [ccusage](https://github.com/ryoppippi/ccusage); daily totals match it within 0.15%. A model without a known price is flagged, never counted as $0. Aggregates survive Claude Code's transcript cleanup.

**5 h / 7 d quota**: read from the cache Claude Code keeps up to date in `~/.claude.json` (CLI and editor extensions alike), nothing to hook up. ↻ (or ⌘R) asks the CLI for a new reading with `claude -p "/usage"`, which uses no tokens; the automatic scan does the same once the reading is over an hour old. Optionally, the assistant's “Turn On” button also hooks a small script into it (`usage-claude-statusline.sh`, sh and `plutil` only) that writes `~/.claude/state/rate-limits.json` and then relays your current status line, which stays displayed. `settings.json` is backed up first (`settings.json.usage-claude.bak`) and “Remove” restores the original status line exactly. If your status line already writes that file, Usage Claude reads it and touches nothing. Claude Desktop's readings (`plan-usage-history.json`) are read too, for the same organization. The most recent reading wins; after an hour, its age is shown instead of the reset time.

**Exclude projects** from the analysis (substrings of the project folder):

```sh
G="<TEAM_ID>.<BUNDLE_ID_PREFIX>.usageclaude"
defaults write "$HOME/Library/Group Containers/$G/Library/Preferences/$G" usage.excludedProjects -array my-project
```

### Install

No signed binary is distributed: build from source.

Requirements: macOS 27+, Xcode 27 signed in with an Apple Development account, [`xcodegen`](https://github.com/yonaskolb/XcodeGen). Claude Code doesn't need to be installed: Brief's setup assistant handles it.

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig   # set your Team ID and bundle ID prefix
xcodegen generate
for s in Brief UsageClaude; do
  xcodebuild build -project Brief.xcodeproj -scheme $s -configuration Release \
    -destination 'platform=macOS' -derivedDataPath build/dd -allowProvisioningUpdates
done
cp -R build/dd/Build/Products/Release/{Brief,"Usage Claude"}.app /Applications/
open /Applications/Brief.app "/Applications/Usage Claude.app"
```

Widgets: right-click the desktop → Edit Widgets → Brief / Usage Claude.

**First launch of Brief**: the setup assistant opens until Claude Code is ready (Brief menu → Setup Assistant… to reopen it). The “Set up” button chains:

1. copy to Applications if Brief runs from the disk image or a read-only volume, then relaunch;
2. Claude Code installation with the official installer (`claude.ai/install.sh`, into `~/.local/bin`, without touching your shell files), or an update if it's too old;
3. sign-in: the page opens in the browser and Brief resumes as soon as it completes (code field as a fallback, “API billing” checkbox);
4. first test with Haiku, saved to the library so the widget has a prompt to show;
5. widget: detected as soon as it's placed on the desktop, with a warning if widgets are hidden there.

Open at login, the global shortcut (first free preset) and history import are set without asking. Direct paste (Accessibility) stays optional. If Claude Code gets signed out later, the panel offers “Fix…”.

**First launch of Usage Claude**: nothing to install or connect, so the assistant is short (right-click the icon → Setup Assistant… to reopen it). It copies the app to Applications if needed, tells you whether Claude Code history exists, guides you through placing the widget (detected as soon as it's placed) and offers the 5 h / 7 d quota as an option. Open at login is registered once the app runs outside the disk image.

Tests (business logic: parsers, system prompt, store, import, pricing, incremental scan, report):

```sh
xcodebuild test -project Brief.xcodeproj -scheme Brief -destination 'platform=macOS' \
  -derivedDataPath build/dd -allowProvisioningUpdates
```

### CLI modes

```sh
B=/Applications/Brief.app/Contents/MacOS/Brief
$B --import                    # import transcripts: found=… added=…
$B --optimize "idea" [--fast]  # result on stdout, timings on stderr
$B --demo idle|thinking|result|library --at x,y
$B --setup check               # state: cli=… loggedIn=… location=… widgets=… hiddenOnDesktop=…
$B --setup install|login|trial|move   # one assistant step, no window
$B --demo-setup start|install|login|trial|widget|done --at x,y
$B --demo-widget small|medium|large --at x,y [--light]

U="/Applications/Usage Claude.app/Contents/MacOS/Usage Claude"
"$U" --usage [days] [--human]    # scan, then cost and tokens per day (comparable to ccusage)
"$U" --demo-widget small|medium|large|xl --period day|week|month|quarter|half --at x,y [--light]
"$U" --demo-popover --period … [--project p] --at x,y [--light]   # menu bar popover
"$U" --demo-analysis overview|forecast|sessions|cache|projects|quota --period … [--project p] [--all-projects] --at x,y
"$U" --setup check               # state: location=… transcripts=… quota=absent|existing|ours cache=true|false widgets=…
"$U" --setup quota-on|quota-off|move   # writes to Claude Code's config: CLAUDE_CONFIG_DIR=<dir> to try it
"$U" --demo-setup move|start|empty|done --at x,y
```

**Demo data**: `bun scripts/demo-data.ts <dir>` generates 180 days of fake transcripts. `CLAUDE_CONFIG_DIR`, `USAGE_DATA_DIR` and `BRIEF_DATA_DIR` point the apps at that folder without touching your real data. For the assistant, `BRIEF_HOME` replaces the home folder (Claude Code probe and install) and `BRIEF_APPLICATIONS_DIR` the copy destination. The GIF is rebuilt from [`demo/`](demo/) (Remotion).

### Privacy

- Everything stays on your Mac: `brief.sqlite` and `usage.sqlite` (SQLite WAL) in `~/Library/Group Containers/<App Group>/`.
- Usage Claude only reads transcripts. The only things leaving the machine are calls to the `claude` CLI: Brief's requests and, for Usage Claude, the `/usage` command that fetches the quota. All run with no tools, no MCP, no settings and no session persistence, from a neutral folder so no project `CLAUDE.md` is loaded.
- The assistant downloads Claude Code's official installer from `claude.ai` only when the CLI is missing.
- Usage Claude writes to Claude Code's config (`settings.json`, status line) only on a “Turn On” click, and the script it adds only writes a local file.
- No server, no telemetry, no analytics.

---

## Structure

```
Config/               Base.xcconfig (committed) · Local.xcconfig (yours, git-ignored)
Sources/Common/       SQLite, Theme, AppIdentity, TranscriptImporter          · both apps
Sources/App/          Brief: AppDelegate, NSPanel, SwiftUI views, Carbon hotkey, AX paste
Sources/Core/         Brief: Optimizer (claude CLI, stream-json, parser)
Sources/Shared/       Brief: PromptStore (FTS5)                               · app + widget
Sources/Widget/       Brief: WidgetKit extension
Sources/UsageApp/     Usage Claude: AppDelegate, menu bar, popover, analysis window, demos
Sources/UsageCore/    Usage Claude: UsageScanner (incremental scan)
Sources/UsageShared/  Usage Claude: pricing, store, views and charts         · app + widget
Sources/UsageWidget/  Usage Claude: WidgetKit extension
scripts/              demo-data.ts (fake transcripts), make-icon.swift
demo/                 Remotion project for docs/demo-en.gif and docs/demo-fr.gif
```

Changelog: [CHANGELOG.md](CHANGELOG.md) · License: [MIT](LICENSE).
