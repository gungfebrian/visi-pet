import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import { resolve } from "node:path";

export default defineConfig({
  plugins: [react()],
  base: "./",
  build: {
    outDir: "dist-pet",
    emptyOutDir: true,
    rollupOptions: {
      input: {
        pet: resolve(__dirname, "pet.html"),
        glass: resolve(__dirname, "glass.html"),
      },
    },
  },
});
