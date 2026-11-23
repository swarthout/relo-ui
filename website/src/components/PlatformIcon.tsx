import React from "react";

// Lucide geometry from components/registry/lucide.json (smartphone, bot, globe, atom).
// See components/licenses/LUCIDE.txt.
const paths = {
  ios: [
    "M7 2H17A2 2 0 0 1 19 4V20A2 2 0 0 1 17 22H7A2 2 0 0 1 5 20V4A2 2 0 0 1 7 2Z",
    "M12 18h.01",
  ],
  android: [
    "M12 8V4H8",
    "M6 8H18A2 2 0 0 1 20 10V18A2 2 0 0 1 18 20H6A2 2 0 0 1 4 18V10A2 2 0 0 1 6 8Z",
    "M2 14h2",
    "M20 14h2",
    "M15 13v2",
    "M9 13v2",
  ],
  web: [
    "M22 12A10 10 0 1 0 2 12A10 10 0 1 0 22 12Z",
    "M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20",
    "M2 12h20",
  ],
  react: [
    "M13 12A1 1 0 1 0 11 12A1 1 0 1 0 13 12Z",
    "M20.2 20.2c2.04-2.03.02-7.36-4.5-11.9-4.54-4.52-9.87-6.54-11.9-4.5-2.04 2.03-.02 7.36 4.5 11.9 4.54 4.52 9.87 6.54 11.9 4.5Z",
    "M15.7 15.7c4.52-4.54 6.54-9.87 4.5-11.9-2.03-2.04-7.36-.02-11.9 4.5-4.52 4.54-6.54 9.87-4.5 11.9 2.03 2.04 7.36.02 11.9-4.5Z",
  ],
};

export default function PlatformIcon({
  platform,
}: {
  platform: keyof typeof paths;
}) {
  return (
    <svg
      aria-hidden="true"
      focusable="false"
      className="platform-icon"
      viewBox="0 0 24 24"
      width="1em"
      height="1em"
      fill="none"
      stroke="currentColor"
      strokeWidth="2"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      {paths[platform].map((path) => <path key={path} d={path} />)}
    </svg>
  );
}
