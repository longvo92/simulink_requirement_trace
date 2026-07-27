function model = make_demo_model(model)
%MAKE_DEMO_MODEL Build a throwaway model that exercises the collapse rule.
%   model = make_demo_model()          uses the name 'logic_trace_demo'
%   model = make_demo_model(name)      uses NAME instead
%
%   Structure (all Inport/Outport blocks at model root, so the scope is
%   the model itself):
%
%       A ──┐
%           ├─(+)─ AddAB ─┬──────────────────► C   (out 1)
%       B ──┘             ├─(+ One)─ PlusOne ─► D   (out 2)
%                         └─[Goto sigC]
%                                 [From sigC]─(*0.5)► F  (out 3, in Filter)
%       E ──(*2)─ GainE ─────────────────────► G   (out 4)
%
%   Expected trace result with CollapseAtOutport on:
%
%       C : inports A,B      derivedFrom -
%       D : inports -        derivedFrom C     (branch off the same signal)
%       F : inports -        derivedFrom C     (reached through Goto/From
%                                               and a subsystem boundary)
%       G : inports E        derivedFrom -     (independent path)
%
%   Run it, then trace each outport and compare:
%       addpath('logic_trace'); make_demo_model; trace_gui

if nargin < 1 || isempty(model)
    model = 'logic_trace_demo';
end
model = char(model);

if bdIsLoaded(model)
    close_system(model, 0);
end
new_system(model);

add_block('simulink/Sources/In1', [model '/A'], ...
    'Port', '1', 'Position', [30 40 60 60]);
add_block('simulink/Sources/In1', [model '/B'], ...
    'Port', '2', 'Position', [30 100 60 120]);
add_block('simulink/Sources/In1', [model '/E'], ...
    'Port', '3', 'Position', [30 330 60 350]);

add_block('simulink/Math Operations/Sum', [model '/AddAB'], ...
    'Inputs', '++', 'Position', [140 50 170 110]);
add_block('simulink/Sources/Constant', [model '/One'], ...
    'Value', '1', 'Position', [140 190 170 210]);
add_block('simulink/Math Operations/Sum', [model '/PlusOne'], ...
    'Inputs', '++', 'Position', [260 140 290 200]);
add_block('simulink/Signal Routing/Goto', [model '/GotoC'], ...
    'GotoTag', 'sigC', 'TagVisibility', 'global', ...
    'Position', [260 250 310 270]);
add_block('simulink/Math Operations/Gain', [model '/GainE'], ...
    'Gain', '2', 'Position', [140 325 170 355]);

% Empty container: the library Subsystem ships with a wired In1/Out1 pair
% that would have to be deleted again.
add_block('built-in/SubSystem', [model '/Filter'], ...
    'Position', [260 290 330 320]);
add_block('simulink/Signal Routing/From', [model '/Filter/FromC'], ...
    'GotoTag', 'sigC', 'Position', [30 30 80 50]);
add_block('simulink/Math Operations/Gain', [model '/Filter/K'], ...
    'Gain', '0.5', 'Position', [140 25 170 55]);
add_block('simulink/Sinks/Out1', [model '/Filter/out'], ...
    'Port', '1', 'Position', [240 30 270 50]);
add_line([model '/Filter'], 'FromC/1', 'K/1',  'autorouting', 'on');
add_line([model '/Filter'], 'K/1',     'out/1', 'autorouting', 'on');

add_block('simulink/Sinks/Out1', [model '/C'], ...
    'Port', '1', 'Position', [430 70 460 90]);
add_block('simulink/Sinks/Out1', [model '/D'], ...
    'Port', '2', 'Position', [430 160 460 180]);
add_block('simulink/Sinks/Out1', [model '/F'], ...
    'Port', '3', 'Position', [430 295 460 315]);
add_block('simulink/Sinks/Out1', [model '/G'], ...
    'Port', '4', 'Position', [430 330 460 350]);

add_line(model, 'A/1',       'AddAB/1',   'autorouting', 'on');
add_line(model, 'B/1',       'AddAB/2',   'autorouting', 'on');
add_line(model, 'AddAB/1',   'C/1',       'autorouting', 'on');
add_line(model, 'AddAB/1',   'PlusOne/1', 'autorouting', 'on');
add_line(model, 'AddAB/1',   'GotoC/1',   'autorouting', 'on');
add_line(model, 'One/1',     'PlusOne/2', 'autorouting', 'on');
add_line(model, 'PlusOne/1', 'D/1',       'autorouting', 'on');
add_line(model, 'Filter/1',  'F/1',       'autorouting', 'on');
add_line(model, 'E/1',       'GainE/1',   'autorouting', 'on');
add_line(model, 'GainE/1',   'G/1',       'autorouting', 'on');

open_system(model);
end
