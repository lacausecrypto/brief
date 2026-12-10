#!/usr/bin/env bun
// Données fictives pour les captures : transcripts Claude Code sur 180 jours, quota, dossiers de bases vides.
// Usage : bun scripts/demo-data.ts <dossier> [--lang fr|en]   puis voir scripts/demo-capture.sh
import { mkdirSync, rmSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";

const USAGE = "usage : bun scripts/demo-data.ts <dossier> [--lang fr|en]";
const args = process.argv.slice(2);
const langAt = args.indexOf("--lang");
const lang = langAt === -1 ? "fr" : args[langAt + 1];
if (lang !== "fr" && lang !== "en") throw new Error(`langue inconnue : ${lang ?? "(vide)"}\n${USAGE}`);
const positional = args.filter((_, i) => langAt === -1 || (i !== langAt && i !== langAt + 1));
if (positional.length !== 1) throw new Error(USAGE);
const out = positional[0] as string;
const root = resolve(out);
rmSync(root, { recursive: true, force: true });

// PRNG déterministe (mulberry32) : deux runs donnent les mêmes données, donc les mêmes captures.
let seed = 42;
const rand = () => {
  seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};
const pick = <T>(xs: readonly T[]): T => xs[Math.floor(rand() * xs.length)] as T;
const between = (a: number, b: number) => Math.round(a + rand() * (b - a));

const projects = [
  { name: "atlas", weight: 5 },
  { name: "notes-app", weight: 3 },
  { name: "api-gateway", weight: 2 },
  { name: "design-system", weight: 2 },
  { name: "cli-tools", weight: 1 },
  { name: "blog", weight: 1 },
] as const;
const weighted = projects.flatMap((p) => Array(p.weight).fill(p.name) as string[]);

const promptsFr = [
  "refais la page réglages, sections pliables, soit rigoureux",
  "ajoute un mode sombre au tableau de bord",
  "le build échoue sur la CI, trouve la cause",
  "écris les tests du parseur de dates",
  "plan pour migrer l'auth vers des passkeys",
  "critique l'onboarding, prochaine meilleure action",
  "optimise la requête des factures, elle prend 2 s",
  "refactor du store, pas d'abstraction prématurée",
  "audit d'accessibilité de la navigation",
  "rédige le changelog de la 1.4",
  "le widget ne se met pas à jour, diagnostique",
  "ajoute la pagination à l'API des commentaires",
] as const;
const promptsEn = [
  "redo the settings page, collapsible sections, be rigorous",
  "add a dark mode to the dashboard",
  "the build fails on CI, find the cause",
  "write the tests for the date parser",
  "plan to migrate auth to passkeys",
  "critique the onboarding, next best action",
  "speed up the invoices query, it takes 2 s",
  "refactor the store, no premature abstraction",
  "accessibility audit of the navigation",
  "write the 1.4 changelog",
  "the widget doesn't update, diagnose it",
  "add pagination to the comments API",
] as const;
const prompts = lang === "en" ? promptsEn : promptsFr;

const models = [
  { id: "claude-opus-5-5", weight: 6 },
  { id: "claude-sonnet-5-5", weight: 3 },
  { id: "claude-fable-5-2", weight: 1 },
] as const;
const modelPool = models.flatMap((m) => Array(m.weight).fill(m.id) as string[]);

const DAY = 86_400_000;
const now = Date.now();
let msg = 0;
let prompted = 0;

const iso = (t: number) => new Date(t).toISOString();
const assistant = (t: number, model: string, context: number, sub = false) => {
  msg += 1;
  const write = sub ? between(2_000, 12_000) : between(1_000, 18_000);
  return JSON.stringify({
    type: "assistant",
    requestId: `req_${msg}`,
    timestamp: iso(t),
    message: {
      id: `msg_${msg}`,
      model,
      usage: {
        input_tokens: between(5, 400),
        cache_creation_input_tokens: write,
        cache_creation: { ephemeral_1h_input_tokens: rand() < 0.3 ? write : 0 },
        cache_read_input_tokens: Math.max(0, context - write),
        output_tokens: between(150, 2_500),
        speed: "standard",
      },
    },
  });
};

for (let day = 179; day >= 0; day--) {
  const date = new Date(now - day * DAY);
  const weekend = date.getDay() === 0 || date.getDay() === 6;
  // Activité qui monte sur la période, plus calme le week-end.
  const ramp = 0.4 + 0.6 * ((179 - day) / 179);
  const sessions = Math.round((weekend ? 1.5 : 5) * ramp * (0.6 + rand() * 0.8));
  for (let s = 0; s < sessions; s++) {
    const project = pick(weighted);
    const sid = `${day}-${s}-${Math.floor(rand() * 1e9).toString(16)}`;
    const dir = join(root, "claude/projects", `-Users-demo-dev-${project}`);
    mkdirSync(dir, { recursive: true });
    const hour = weekend ? between(10, 18) : pick([9, 10, 11, 14, 15, 16, 17, 21]);
    let t = new Date(date.getFullYear(), date.getMonth(), date.getDate(), hour, between(0, 59)).getTime();
    if (t > now) t = now - between(10, 120) * 60_000;
    const model = pick(modelPool);
    const lines: string[] = [];
    const text = pick(prompts);
    lines.push(
      JSON.stringify({
        type: "user",
        entrypoint: "cli",
        cwd: `/Users/demo/dev/${project}`,
        timestamp: iso(t),
        uuid: `u-${sid}`,
        message: { role: "user", content: text },
      }),
    );
    prompted += 1;
    const calls = between(15, 70);
    let context = between(25_000, 60_000);
    const peak = rand() < 0.15 ? 260_000 : 200_000;
    for (let c = 0; c < calls; c++) {
      t += between(20, 90) * 1000;
      if (t > now) break;
      context = Math.min(peak, context + between(1_500, 7_000));
      lines.push(assistant(t, model, context));
    }
    writeFileSync(join(dir, `${sid}.jsonl`), lines.join("\n") + "\n");

    // Un subagent Haiku une session sur trois.
    if (rand() < 0.33) {
      const subDir = join(dir, sid, "subagents");
      mkdirSync(subDir, { recursive: true });
      const subLines = Array.from({ length: between(8, 25) }, (_, i) =>
        assistant(Math.min(now, t - i * 15_000), "claude-haiku-5-5", between(20_000, 90_000), true),
      );
      writeFileSync(join(subDir, "agent-1.jsonl"), subLines.join("\n") + "\n");
    }
  }
}

mkdirSync(join(root, "claude/state"), { recursive: true });
writeFileSync(
  join(root, "claude/state/rate-limits.json"),
  JSON.stringify({
    ts: Math.floor(now / 1000),
    five_hour: { used_percentage: 38, resets_at: Math.floor(now / 1000) + 2 * 3600 },
    seven_day: { used_percentage: 61, resets_at: Math.floor(now / 1000) + 3 * 86_400 },
  }),
);
mkdirSync(join(root, "usage"), { recursive: true });
mkdirSync(join(root, "brief"), { recursive: true });

console.log(`DEMO_DATA root=${root} sessions_with_prompt=${prompted} calls=${msg}`);
