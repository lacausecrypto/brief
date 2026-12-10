import type { ReactNode } from "react";
import { AbsoluteFill, Easing, Img, interpolate, staticFile, useCurrentFrame, useVideoConfig } from "remotion";
import { COPY, type Caption, type Lang, SCENES, type Scene, T } from "./tokens";

const IMG_PX_PER_PT = 2; // captures Retina

const Keys = ({ keys }: { keys: string }) => (
  <span
    style={{
      fontFamily: T.font,
      fontWeight: 600,
      color: T.accent,
      background: T.chipBg,
      border: `1.5px solid ${T.chipBorder}`,
      borderRadius: 12,
      padding: "4px 18px",
      marginRight: 20,
    }}
  >
    {keys}
  </span>
);

const CaptionPill = ({ caption, local, total }: { caption: Caption; local: number; total: number }) => {
  const f = T.fade;
  const opacity = interpolate(local, [f, f + 5, total - f - 5, total - f], [0, 1, 1, 0], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
  });
  return (
  <div
    style={{
      position: "absolute",
      bottom: 56,
      opacity,
      left: 0,
      right: 0,
      display: "flex",
      justifyContent: "center",
    }}
  >
    <div
      style={{
        display: "flex",
        alignItems: "center",
        fontFamily: T.font,
        fontSize: 46,
        color: T.fg,
        background: T.pillBg,
        border: `1.5px solid ${T.pillBorder}`,
        borderRadius: T.radius + 8,
        padding: "16px 34px",
        boxShadow: "0 12px 40px rgba(0,0,0,0.45)",
      }}
    >
      {caption.keys ? <Keys keys={caption.keys} /> : null}
      {caption.keys ? <span style={{ color: T.fgDim, marginRight: 16 }}>—</span> : null}
      <span style={{ fontWeight: 500 }}>{caption.text}</span>
    </div>
  </div>
  );
};

export const Demo = ({ lang }: { lang: Lang }) => {
  const frame = useCurrentFrame();
  return (
    <AbsoluteFill style={{ background: T.bg }}>
      {SCENES.map((s) => (
        <SceneWrap key={s.id} scene={s} frame={frame} lang={lang} />
      ))}
    </AbsoluteFill>
  );
};

const SceneWrap = ({ scene, frame, lang }: { scene: Scene; frame: number; lang: Lang }) => {
  const from = Math.round(scene.start * T.fps);
  const total = Math.round(scene.dur * T.fps);
  const local = frame - from;
  if (local < 0 || local > total) return null;
  const opacity =
    scene.id === "title"
      ? interpolate(local, [total - T.fade, total], [1, 0], { extrapolateLeft: "clamp" })
      : interpolate(local, [0, T.fade, total - T.fade, total], [0, 1, 1, 0], {
          extrapolateLeft: "clamp",
          extrapolateRight: "clamp",
        });
  let body: ReactNode;
  if (scene.kind === "shot") body = <SizedShot scene={scene} local={local} total={total} lang={lang} />;
  else body = <TextScene scene={scene} local={local} lang={lang} />;
  return (
    <AbsoluteFill style={{ opacity }}>
      {body}
      {scene.caption ? <CaptionPill caption={scene.caption[lang]} local={local} total={total} /> : null}
    </AbsoluteFill>
  );
};

const SizedShot = ({ scene, local, total, lang }: { scene: Scene; local: number; total: number; lang: Lang }) => {
  const shot = scene.shot;
  if (!shot) throw new Error(`scène ${scene.id} sans capture`);
  const t = interpolate(local, [0, total], [0, 1], { easing: Easing.inOut(Easing.cubic), extrapolateRight: "clamp" });
  const y = interpolate(t, [0, 1], shot.y);
  const zoom = interpolate(t, [0, 1], shot.zoom);
  const w = (NATIVE[shot.file] / IMG_PX_PER_PT) * shot.scale;
  return (
    <AbsoluteFill style={{ overflow: "hidden" }}>
      <div
        style={{
          position: "absolute",
          left: "50%",
          top: y,
          width: w,
          transform: `translateX(-50%) scale(${zoom})`,
          transformOrigin: "50% 0%",
        }}
      >
        <Img src={staticFile(`${lang}/${shot.file}`)} style={{ display: "block", width: "100%" }} />
      </div>
    </AbsoluteFill>
  );
};

// Largeur native (px) de chaque capture : (largeur du panneau + 2 × marge 28 pt) × 2.
const NATIVE: Record<string, number> = {
  "brief-idle.png": (672 + 56) * 2,
  "brief-thinking.png": (672 + 56) * 2,
  "brief-result.png": (672 + 56) * 2,
  "brief-library.png": (672 + 56) * 2,
  "usage-widget.png": (416 + 56) * 2,
  "usage-overview.png": (1060 + 56) * 2,
  "usage-sessions.png": (1060 + 56) * 2,
  "usage-projects.png": (1060 + 56) * 2,
};

const TextScene = ({ scene, local, lang }: { scene: Scene; local: number; lang: Lang }) => {
  const rise = interpolate(local, [0, 18], [24, 0], { easing: Easing.out(Easing.cubic), extrapolateRight: "clamp" });
  const common = { fontFamily: T.font, color: T.fg, textAlign: "center" as const };
  if (scene.kind === "title") {
    return (
      <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", transform: `translateY(${rise}px)` }}>
        <div style={{ ...common, fontSize: 112, fontWeight: 700, letterSpacing: -2 }}>
          Brief <span style={{ color: T.accent }}>·</span> Usage Claude
        </div>
        <div style={{ ...common, fontSize: 48, color: T.fgDim, marginTop: 20 }}>{COPY[lang].tagline}</div>
      </AbsoluteFill>
    );
  }
  return (
    <AbsoluteFill style={{ alignItems: "center", justifyContent: "center", transform: `translateY(${rise}px)` }}>
      <div style={{ ...common, fontSize: 60, fontWeight: 600 }}>{COPY[lang].end}</div>
      <div style={{ ...common, fontSize: 52, color: T.accent, marginTop: 28, fontFamily: T.mono }}>
        github.com/lacausecrypto/brief
      </div>
    </AbsoluteFill>
  );
};
