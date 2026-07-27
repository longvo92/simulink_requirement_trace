# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository layout

- `logic_trace/` — component 1+2 (implemented): outport-to-input tracing with the
  collapse rule. This is the engine the combined workflow uses.
  - `ModelGraph.m` — static connectivity (`get_param` only; no compile, no
    Simulink Check). Resolves subsystem hierarchy, Goto/From, Data Store pairs.
  - `TraceEngine.m` — backward BFS from a system-level Outport. With
    `CollapseAtOutport` (default on) the walk stops at any sibling Outport
    already carrying the signal and records `derivedFrom` instead of re-tracing
    that logic. Also does the highlight and the JSON/CSV export.
  - `trace_gui.m` — thin uifigure GUI (model + scope pick, outport list, Trace /
    Trace All / Clear / Export).
  - `make_demo_model.m` — builds a throwaway model covering branch, Goto/From and
    subsystem cases, with the expected trace result in its help text. Use it to
    verify changes; there is no other test.
  - `README.md` — usage, the collapse rule, the JSON contract, known limits.
- `model_slicer/` — superseded by `logic_trace/`, kept for ad-hoc up/down tracing
  around an arbitrary block. Wraps `slslicer` and therefore needs Simulink Check;
  it has no collapse rule, so do not use it for requirement tracing.
- `arxml_reader_py/` — component 3 (implemented): Python parser + browser for AUTOSAR
  Classic 4.x ARXML. Core (`arxml_reader.py`) is stdlib-only (auto-uses lxml if installed),
  with a CLI mode for CI (`python arxml_reader.py <src> --export dir`). GUI
  (`arxml_gui.py`) is tkinter; the Graph tab needs networkx + matplotlib (optional).
  Verified end-to-end against a synthetic Classic 4.x sample.
- `examples/` — sample ARXML file(s) for manually exercising `arxml_reader_py` (e.g.
  `demo_evcc_system.arxml`: 3 nested compositions, assembly + delegation connectors).
- Each future component (requirement checker, combined workflow) gets its own top-level
  folder, same headless-core + thin-UI split.

## Running

```matlab
addpath('logic_trace'); trace_gui          % GUI
% headless: eng = TraceEngine('mymodel'); eng.Scope = 'mymodel/SWC';
%           res = eng.traceOutport('mymodel/SWC/TorqueCmd');
%           eng.exportTrace('trace_export', eng.traceAllOutports());

addpath('model_slicer'); slicer_gui        % legacy, needs Simulink Check
```

`logic_trace` requires MATLAB R2021a+ and Simulink only; `model_slicer` additionally needs
Simulink Check (`slslicer`). No test suite; code cannot be run outside MATLAB, so verify
`logic_trace` changes with `make_demo_model` and check the four outports against the table
in its help text.

```bash
cd arxml_reader_py && python arxml_gui.py                       # GUI
python arxml_reader.py <file-or-folder> --export out_dir        # CLI / CI
```

Python core needs only the stdlib (3.9+); `pip install -r arxml_reader_py/requirements.txt`
for faster parsing (lxml) and the Graph tab (networkx + matplotlib). No test suite yet —
verify changes against `examples/demo_evcc_system.arxml`.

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
