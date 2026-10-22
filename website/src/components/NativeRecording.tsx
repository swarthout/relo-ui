import React, { useEffect, useState } from "react";
import useBaseUrl from "@docusaurus/useBaseUrl";
import Link from "@docusaurus/Link";

export default function NativeRecording({
  example = "fieldtrip",
}: {
  example?: "fieldtrip" | "sidequest";
}) {
  const root = useBaseUrl("/");
  const [available, setAvailable] = useState(false);
  useEffect(() => {
    const controller = new AbortController();
    fetch(`${root}demos/native.json`, { signal: controller.signal })
      .then((response) => response.json())
      .then((value) => setAvailable(Boolean(value[example])))
      .catch(() => {});
    return () => controller.abort();
  }, [root, example]);
  return (
    <div className="native-recording">
      {available && (
        <video
          controls
          playsInline
          preload="metadata"
          poster={`${root}media/${example}-poster.jpg`}
          aria-label={`iOS UIKit ${example === "fieldtrip" ? "Fieldtrip travel" : "Sidequest game-store"} example recording`}
        >
          <source src={`${root}media/${example}-ios.mp4`} type="video/mp4" />
          <track
            kind="captions"
            src={`${root}${example}-captions.vtt`}
            srcLang="en"
            label="Visual description"
            default
          />
        </video>
      )}
      <div>
        <span className="eyebrow">Running in UIKit</span>
        <h3>Watch the iOS example.</h3>
        <p>
          {example === "fieldtrip"
            ? "Fieldtrip uses the same XML for its browser preview and native travel planner."
            : "Sidequest uses the same XML for its browser preview and native game store."}{" "}
          The iOS host supplies UIKit rendering and app services.
        </p>
        <p className="small-note">
          {available
            ? "Recorded in an iOS simulator, without audio."
            : "Run the native gallery to inspect the same document contract on your device or simulator."}
        </p>
        <Link className="text-link" to="/docs/getting-started">
          Run the native examples →
        </Link>
      </div>
    </div>
  );
}
