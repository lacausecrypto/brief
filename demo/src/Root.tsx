import { Composition } from "remotion";
import { Demo } from "./Demo";
import { T, TOTAL_SECONDS } from "./tokens";

export const Root = () => (
  <Composition
    id="demo"
    component={Demo}
    durationInFrames={Math.round(TOTAL_SECONDS * T.fps)}
    fps={T.fps}
    width={T.width}
    height={T.height}
  />
);
