import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
const digest = (ext: string) => createHash("sha256").update(readFileSync(new URL("../agent/fswl-agent." + ext, import.meta.url))).digest("hex");
export default defineConfig({
  base: "/monitor/",
  define: { __PROBES__: JSON.stringify({linux:digest("py"),windows:digest("ps1")}) },
  plugins: [react()],
  server: { port: 5176, proxy: { "/monitor/api": "http://127.0.0.1:8796" } }
});
