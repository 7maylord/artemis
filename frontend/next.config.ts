import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Static-compatible build: no server routes, database, or privileged keys.
  output: "export",
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
