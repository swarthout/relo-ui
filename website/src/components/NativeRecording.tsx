import React, { useEffect, useState } from "react";
import useBaseUrl from "@docusaurus/useBaseUrl";
import Link from "@docusaurus/Link";
import PlatformIcon from "./PlatformIcon";

type NativeMedia = { video: boolean; poster: boolean };

export default function NativeRecording({
  example = "fieldtrip",
}: {
  example?: "fieldtrip" | "sidequest";
}) {
  const root = useBaseUrl("/");
  const [media, setMedia] = useState<Record<string, NativeMedia>>({});
  const available = media[example];
  useEffect(() => {
    const controller = new AbortController();
    fetch(`${root}demos/native.json`, { signal: controller.signal })
      .then((response) => (response.ok ? response.json() : {}))
      .then(setMedia)
      .catch(() => {});
    return () => controller.abort();
  }, [root]);
  return (
    <div className="native-recording">
      {available?.video && (
        <video
          controls
          playsInline
          preload="metadata"
          poster={
            available.poster ? `${root}media/${example}-poster.jpg` : undefined
          }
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
        <span className="eyebrow platform-label">
          <PlatformIcon platform="ios" /> UIKit
        </span>
        <h3>
          {available?.video ? "Watch the iOS example." : "Run the iOS example."}
        </h3>
        <p>
          {example === "fieldtrip"
            ? "Fieldtrip’s browser preview and native travel planner share a screen template."
            : "Sidequest’s browser preview and native game store share a screen template."}{" "}
          The iOS host supplies UIKit rendering and app services.
        </p>
        {available?.video && (
          <p className="small-note">Recorded in an iOS simulator, without audio.</p>
        )}
        <Link className="text-link" to="/docs/getting-started#run-the-repository-examples">
          Run the native examples →
        </Link>
      </div>
    </div>
  );
}
