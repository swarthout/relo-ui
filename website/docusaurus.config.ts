import type { Config } from "@docusaurus/types";
import type { Options, ThemeConfig } from "@docusaurus/preset-classic";
import { themes } from "prism-react-renderer";

const config: Config = {
  title: "Relo UI",
  tagline: "Beautiful, dynamic apps. Delivered faster than ever.",
  favicon: "img/relo.svg",
  url:
    process.env.RELO_DOCS_URL ||
    "https://relo-ui-documentation.faircoati10.chatgpt.site",
  baseUrl: process.env.RELO_DOCS_BASE_URL || "/",
  organizationName: "swarthout",
  projectName: "relo-ui",
  trailingSlash: true,
  onBrokenLinks: "throw",
  markdown: { hooks: { onBrokenMarkdownLinks: "throw" } },
  presets: [
    [
      "classic",
      {
        docs: {
          sidebarPath: "./sidebars.ts",
          editUrl: "https://github.com/swarthout/relo-ui/edit/main/website/",
        },
        blog: false,
        theme: { customCss: "./src/css/custom.css" },
      } satisfies Options,
    ],
  ],
  themeConfig: {
    image: "img/relo-social.svg",
    colorMode: { respectPrefersColorScheme: true, defaultMode: "light" },
    navbar: {
      title: "Relo UI",
      logo: { alt: "", src: "img/relo.svg" },
      items: [
        {
          to: "/docs/intro",
          label: "Docs",
          position: "left",
          activeBaseRegex: "/docs/(?!components)",
        },
        { to: "/docs/components", label: "Components", position: "left" },
        { to: "/examples", label: "Examples", position: "left" },
        {
          to: "/playground",
          label: "Playground",
          position: "right",
          className: "nav-playground",
        },
        {
          href: "https://github.com/swarthout/relo-ui",
          label: "GitHub ↗",
          position: "right",
        },
        { type: "search", position: "right" },
      ],
    },
    footer: {
      style: "light",
      links: [
        {
          title: "Build",
          items: [
            { label: "Get started", to: "/docs/getting-started" },
            { label: "Components", to: "/docs/components" },
            { label: "Motion", to: "/docs/motion" },
          ],
        },
        {
          title: "Explore",
          items: [
            { label: "Playground", to: "/playground" },
            { label: "Examples", to: "/examples" },
            { label: "Write Relo with AI", to: "/docs/ai/development" },
          ],
        },
        {
          title: "Project",
          items: [
            { label: "GitHub", href: "https://github.com/swarthout/relo-ui" },
            { label: "Status & contributing", to: "/docs/project" },
          ],
        },
      ],
      copyright: "Relo UI · Server-driven native UI",
    },
    prism: {
      theme: themes.github,
      darkTheme: themes.dracula,
      additionalLanguages: [
        "kotlin",
        "swift",
        "python",
        "bash",
        "json",
        "markup",
      ],
    },
    docs: { sidebar: { hideable: true } },
  } satisfies ThemeConfig,
};
export default config;
