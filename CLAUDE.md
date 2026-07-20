# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository layout

- `model_slicer/` — component 1 (implemented): GUI-driven Model Slicer tracing tool.
  - `SlicerCore.m` — headless logic (handle class wrapping `slslicer` from Simulink Check);
    the combined workflow must call this directly, never the GUI.
  - `slicer_gui.m` — thin uifigure GUI on top (Trace Up/Down/Both, Clear, Export Ports).
  - `README.md` — usage, requirements, and the JSON export contract for tool 2.
- Each future component (ARXML reader, requirement checker, combined workflow) gets its own
  top-level folder, same headless-core + thin-UI split.

## Running

```matlab
addpath('model_slicer'); slicer_gui        % GUI
% headless: core = SlicerCore(); core.trace(block, 'upstream'); core.exportPorts(dir);
```

Requires MATLAB R2021a+, Simulink, Simulink Check (`slslicer`). No tests yet; code cannot be
run outside MATLAB, so verify changes by running in a MATLAB session with a model open.

## Goal

Build a MATLAB/Simulink toolset for tracing Simulink model logic against system requirements,
combining model-slicing, ARXML parsing, and requirement-to-signal tracing into one workflow.

## Planned components

1. **Model slicer (scripted, GUI-driven)** — script Simulink model slicing (upstream/downstream/
   bothstream trace) and expose it through a GUI so a user can click a block, then trigger
   trace-up / trace-down / trace-both from the GUI to highlight all related logic in the model.

2. **Port export for cross-tool trace** — export the port information gathered during slicing
   (signal/port names, block paths) so a second tool can check whether a given output was
   correctly derived from the inputs required at system level. This requires reading ARXML files
   to resolve port information, since the requirement-level check happens at the ARXML/system
   boundary, not just inside the Simulink model.

3. **ARXML reader** — parse and interpret ARXML files (ports, interfaces, mappings) as the data
   source for step 2.

4. **Combined workflow** — tie the above into one pipeline that checks a Simulink model against
   its requirements end-to-end (model trace → port export → ARXML cross-check → pass/fail report).

## Architecture notes for future implementation

- Model slicing should be built as MATLAB functions/scripts first (operating on the Simulink
  model programmatically, e.g. via `slicer` APIs or manual signal/block dependency walking), with
  the GUI as a thin layer on top — keep trace logic callable headlessly so it can run in the
  combined workflow (item 4) without the GUI.
- ARXML parsing is a separate concern from Simulink introspection — keep it as an independent
  module/library so the requirement-check tool (item 2/3) doesn't depend on having a Simulink
  session open.
- The port-export format (item 2) is the contract between the Simulink-side tool and the
  ARXML/requirement-side tool — define it deliberately since both tools depend on it.
