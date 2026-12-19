import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { GlassPanelApp } from "./GlassPanelApp";
import "./glass.css";

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <GlassPanelApp />
  </StrictMode>,
);
