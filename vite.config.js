import { defineConfig } from 'vite';
import fs from 'node:fs';
import path from 'node:path';

// public/car/ holds a local-only vehicle pack (git-ignored). It is served by the dev server but must never end
// up in a build that could be deployed, so it is stripped from the output.
const keepLocalPackOut = () => {
  let outDir;
  return {
    name: 'keep-local-pack-out',
    apply: 'build',
    configResolved(c) { outDir = path.resolve(c.root, c.build.outDir); },
    closeBundle() { fs.rmSync(path.join(outDir, 'car'), { recursive: true, force: true }); },
  };
};

// GitHub Pages serves the site from /car-wash/; local dev stays at /
export default defineConfig({
  base: process.env.BASE_PATH || '/',
  plugins: [keepLocalPackOut()],
});
