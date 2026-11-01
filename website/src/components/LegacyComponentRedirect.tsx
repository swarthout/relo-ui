import { useEffect } from "react";
import useBaseUrl from "@docusaurus/useBaseUrl";
import pages from "@site/.generated/reference-index.json";

/** Keep previously shared family query links pointing at their canonical page. */
export default function LegacyComponentRedirect() {
  const root = useBaseUrl("/");
  useEffect(() => {
    const family = new URLSearchParams(location.search).get("component");
    const route = `/docs/reference/components/${family}`;
    if (family && pages.some((page) => page.url === route))
      location.replace(root + route.slice(1) + location.hash);
  }, [root]);
  return null;
}
