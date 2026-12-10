export const T = {
  bg: "#0d1017",
  fg: "#f2f4f8",
  fgDim: "rgba(242,244,248,0.62)",
  accent: "#64d2ff",
  chipBg: "rgba(100,210,255,0.14)",
  chipBorder: "rgba(100,210,255,0.45)",
  pillBg: "rgba(20,24,33,0.88)",
  pillBorder: "rgba(255,255,255,0.10)",
  font: '-apple-system, "SF Pro Display", "Inter", "Helvetica Neue", sans-serif',
  mono: '"SF Mono", ui-monospace, Menlo, monospace',
  radius: 16,
  fps: 30,
  width: 1920,
  height: 1080,
  fade: 6,
} as const;

export type Shot = {
  file: string;
  /** largeur de l'image en pixels source (capture Retina 2x, marges incluses) */
  scale: number;
  /** position verticale du haut de l'image, début -> fin (px de la composition) */
  y: [number, number];
  /** zoom de dérive, début -> fin */
  zoom: [number, number];
};

export type Lang = "en" | "fr";
export const LANGS: Lang[] = ["en", "fr"];

export type Caption = { keys?: string; text: string };

export type Scene = {
  id: string;
  start: number; // secondes
  dur: number;
  kind: "title" | "shot" | "end";
  caption?: Record<Lang, Caption>;
  shot?: Shot;
};

// Les scènes se chevauchent de T.fade frames pour les fondus enchaînés.
export const SCENES: Scene[] = [
  { id: "title", start: 0, dur: 1.5, kind: "title" },
  {
    id: "idle", start: 1.3, dur: 1.3, kind: "shot",
    caption: {
      en: { keys: "⌃⌥Space", text: "drop a raw idea" },
      fr: { keys: "⌃⌥Espace", text: "lance une idée brute" },
    },
    shot: { file: "brief-idle.png", scale: 2.1, y: [340, 340], zoom: [1, 1] },
  },
  {
    id: "thinking", start: 2.4, dur: 1.3, kind: "shot",
    caption: {
      en: { keys: "⌘↩", text: "get a ready-to-paste prompt" },
      fr: { keys: "⌘↩", text: "obtiens un prompt prêt à coller" },
    },
    shot: { file: "brief-thinking.png", scale: 2.1, y: [270, 270], zoom: [1, 1] },
  },
  {
    id: "result", start: 3.5, dur: 2.1, kind: "shot",
    caption: {
      en: { keys: "⌘↩", text: "prompt + acceptance criteria + open questions" },
      fr: { keys: "⌘↩", text: "prompt + critères d'acceptation + questions à trancher" },
    },
    shot: { file: "brief-result.png", scale: 1.75, y: [100, 100], zoom: [1, 1] },
  },
  {
    id: "library", start: 5.4, dur: 1.9, kind: "shot",
    caption: {
      en: { keys: "⌘L", text: "your prompt library" },
      fr: { keys: "⌘L", text: "ta bibliothèque de prompts" },
    },
    shot: { file: "brief-library.png", scale: 1.75, y: [50, -110], zoom: [1, 1] },
  },
  {
    id: "widget", start: 7.1, dur: 1.9, kind: "shot",
    caption: {
      en: { text: "Where your Claude Code tokens go" },
      fr: { text: "Où partent tes tokens Claude Code" },
    },
    shot: { file: "usage-widget.png", scale: 1.8, y: [45, 35], zoom: [1, 1] },
  },
  {
    id: "overview", start: 8.8, dur: 1.9, kind: "shot",
    caption: {
      en: { keys: "⌘1", text: "Analysis — cost, cache, models" },
      fr: { keys: "⌘1", text: "Analyse : coût, cache, modèles" },
    },
    shot: { file: "usage-overview.png", scale: 1.7, y: [40, -260], zoom: [1, 1] },
  },
  {
    id: "sessions", start: 10.5, dur: 1.6, kind: "shot",
    caption: {
      en: { keys: "⌘2", text: "Every session, priced" },
      fr: { keys: "⌘2", text: "Chaque session, chiffrée" },
    },
    shot: { file: "usage-sessions.png", scale: 1.7, y: [40, -240], zoom: [1, 1] },
  },
  {
    id: "projects", start: 11.9, dur: 1.7, kind: "shot",
    caption: {
      en: { keys: "⌘4", text: "Which project burns what, and why" },
      fr: { keys: "⌘4", text: "Quel projet consomme quoi, et pourquoi" },
    },
    shot: { file: "usage-projects.png", scale: 1.7, y: [40, -420], zoom: [1, 1] },
  },
  { id: "end", start: 13.4, dur: 1.6, kind: "end" },
];
export const TOTAL_SECONDS = 15;

export const COPY: Record<Lang, { tagline: string; end: string }> = {
  en: { tagline: "macOS menu bar apps for Claude Code", end: "macOS only · local-first" },
  fr: { tagline: "Apps de barre des menus macOS pour Claude Code", end: "macOS uniquement · local-first" },
};
