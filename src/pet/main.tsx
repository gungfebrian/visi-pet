import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { installPerformanceGovernor } from "./aliveEngine";
import { PetStage } from "./PetStage";
import "./pet.css";

// Install Dynamic WebGL FPS & DPR governor before <Visi> mounts.
installPerformanceGovernor();

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <PetStage />
  </StrictMode>,
);
