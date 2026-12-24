import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const config = fileURLToPath(new URL("../deploy/site_config.py", import.meta.url));
const domain = execFileSync("python3", ["-B", config, "domain"], {encoding:"utf8"}).trim();

const sourceURL = new URL(process.env.FSWL_SOURCE_URL || "https://github.com/oddoov/fswl_monitor_board");
if (sourceURL.protocol !== "https:" || sourceURL.username || sourceURL.password || sourceURL.search) {
  throw new Error("FSWL_SOURCE_URL must be a public HTTPS source URL without credentials or query parameters");
}

// Hash the exact bytes served to each OS, including the configured endpoint.
function agent(ext: string) {
  const fileName = "fswl-agent." + ext;
  const template = readFileSync(new URL("../agent/" + fileName, import.meta.url), "utf8");
  const endpoint = "https://monitor.example.invalid/monitor/api/";
  if (template.split(endpoint).length !== 2) throw new Error("Missing endpoint in " + fileName);
  const source = template.replace(endpoint, "https://" + domain + "/monitor/api/");
  return {fileName, source, hash:createHash("sha256").update(source).digest("hex")};
}
const linux = agent("py"), windows = agent("ps1");

export default defineConfig({
  base: "/monitor/",
  define: {
    __FSWL_DOMAIN__: JSON.stringify(domain),
    __FSWL_SOURCE_URL__: JSON.stringify(sourceURL.href),
    __PROBES__: JSON.stringify({linux:linux.hash,windows:windows.hash})
  },
  plugins: [react(), {
    name: "fswl-probes",
    generateBundle() {
      for (const name of ["LICENSE", "THIRD_PARTY_NOTICES.txt"]) {
        const source = readFileSync(new URL("../" + name, import.meta.url));
        this.emitFile({type:"asset", fileName:name === "LICENSE" ? "LICENSE.txt" : name, source});
      }
      for (const {fileName, source} of [linux, windows]) {
        this.emitFile({type:"asset", fileName, source});
      }
      this.emitFile({type:"asset", fileName:"site.domain", source:domain + "\n"});
    }
  }],
  server: { host:"127.0.0.1", port: 5176, proxy: { "/monitor/api": "http://127.0.0.1:8796" } }
});
