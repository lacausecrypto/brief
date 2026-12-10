import { Composition } from "remotion";
import { Demo } from "./Demo";
import { LANGS, T, TOTAL_SECONDS } from "./tokens";

export const Root = () => (
  <>
    {LANGS.map((lang) => (
      <Composition
        key={lang}
        id={`demo-${lang}`}
        component={Demo}
        defaultProps={{ lang }}
        durationInFrames={Math.round(TOTAL_SECONDS * T.fps)}
        fps={T.fps}
        width={T.width}
        height={T.height}
      />
    ))}
  </>
);
