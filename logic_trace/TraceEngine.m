classdef TraceEngine < handle
    %TRACEENGINE Trace a system-level Outport back to the inputs it needs.
    %   Walks the signal graph backwards from one Outport block and reports
    %   which system-level Inports feed it. With CollapseAtOutport enabled
    %   (default) the walk stops as soon as a signal is already exposed on
    %   another system-level Outport: if A+B=C and D=C+1, tracing D reports
    %   "D is derived from C" plus D's own local logic, instead of dragging
    %   A and B in again - those belong to C's trace.
    %
    %   Headless usage:
    %       eng = TraceEngine('mymodel');
    %       res = eng.traceOutport('mymodel/TorqueCmd');
    %       eng.hilite();                       % colour the model
    %       eng.exportTrace('trace_export');    % JSON + CSV for tool 2
    %       eng.clearHilite();
    %
    %   Requires Simulink only - no Simulink Check, no model compile.
    %
    %   Blocks whose internals cannot be walked structurally (Stateflow,
    %   MATLAB Function, S-functions, referenced models) are treated as
    %   opaque: every input is assumed to feed every output. That
    %   over-approximates - it can report a dependency that does not exist,
    %   but never misses one. They are listed in the result as
    %   opaqueBlocks so a reviewer can judge them.

    properties
        CollapseAtOutport logical = true   % stop at sibling system outports
        Scope char = ''                    % system owning the interface ports
        FadeOthers logical = true          % grey out blocks outside the slice
    end

    properties (SetAccess = private)
        Model  char = ''
        Graph  = []
        Result = struct([])
    end

    properties (Access = private)
        Hilited cell = {}   % blocks currently coloured, for clearHilite
    end

    methods
        function obj = TraceEngine(model)
            if nargin > 0 && ~isempty(model)
                obj.attach(model);
            end
        end

        function attach(obj, model)
            %ATTACH Bind the engine to a loaded model.
            if isnumeric(model)
                model = getfullname(model);
            end
            obj.clearHilite();
            obj.Model  = char(bdroot(model));
            obj.Graph  = ModelGraph(obj.Model);
            obj.Result = struct([]);
            % A scope left over from a previous model would point at a path
            % that no longer resolves; the root is always valid.
            obj.Scope = obj.Model;
        end

        function outports = scopeOutports(obj)
            %SCOPEOUTPORTS Outport blocks at the current scope level.
            obj.assertAttached();
            outports = ModelGraph.levelPorts(obj.effectiveScope(), 'Outport');
        end

        function inports = scopeInports(obj)
            %SCOPEINPORTS Inport blocks at the current scope level.
            obj.assertAttached();
            inports = ModelGraph.levelPorts(obj.effectiveScope(), 'Inport');
        end

        %% ---------------- tracing ------------------------------------ %%

        function res = traceOutport(obj, outportBlock)
            %TRACEOUTPORT Trace one system-level Outport back to its inputs.
            %   res = traceOutport(obj, outportBlock)
            %   outportBlock - path or handle of an Outport block sitting at
            %                  the scope level.
            obj.assertAttached();
            root = obj.resolveOutport(outportBlock);
            scope = get_param(root, 'Parent');
            obj.Scope = scope;

            boundary = obj.boundarySet(root, scope);

            localBlocks  = containers.Map('KeyType', 'char', 'ValueType', 'logical');
            reachedIn    = containers.Map('KeyType', 'char', 'ValueType', 'logical');
            derivedFrom  = containers.Map('KeyType', 'char', 'ValueType', 'logical');
            opaqueBlocks = containers.Map('KeyType', 'char', 'ValueType', 'logical');
            delayBlocks  = containers.Map('KeyType', 'char', 'ValueType', 'logical');
            warnings     = {};

            seenIn  = containers.Map('KeyType', 'double', 'ValueType', 'logical');
            seenSrc = containers.Map('KeyType', 'double', 'ValueType', 'logical');

            localBlocks(root) = true;
            rootPorts = get_param(root, 'PortHandles');
            queue = rootPorts.Inport(:);

            while ~isempty(queue)
                ih = queue(end);
                queue(end) = [];
                if seenIn.isKey(ih)
                    continue
                end
                seenIn(ih) = true;

                sp = obj.Graph.sourcePort(ih);
                if sp == -1
                    warnings{end+1} = sprintf('Unconnected input on %s', ...
                        get_param(ih, 'Parent')); %#ok<AGROW>
                    continue
                end
                if seenSrc.isKey(sp)
                    continue
                end
                seenSrc(sp) = true;

                % The signal itself may already be a system-level output.
                % If so it is a boundary: record the dependency and do not
                % re-derive logic that belongs to that outport's own trace.
                if obj.CollapseAtOutport
                    hits = obj.signalOutports(sp, boundary);
                    if ~isempty(hits)
                        for k = 1:numel(hits)
                            derivedFrom(hits{k}) = true;
                        end
                        continue
                    end
                end

                srcBlk = get_param(sp, 'Parent');
                [next, note] = obj.expandBackward(srcBlk, sp, scope, ...
                    localBlocks, reachedIn, opaqueBlocks, delayBlocks);
                if ~isempty(note)
                    warnings{end+1} = note; %#ok<AGROW>
                end
                queue = [queue; next(:)]; %#ok<AGROW>
            end

            % Report inputs in interface order (port 1, 2, ...); anything
            % reached outside the scope is appended so it cannot be lost.
            scopeIn = ModelGraph.levelPorts(scope, 'Inport');
            reached = keys(reachedIn)';
            ordered = scopeIn(ismember(scopeIn, reached));
            extra   = sort(setdiff(reached, ordered));

            res = struct();
            res.model       = obj.Model;
            res.scope       = scope;
            res.collapse    = obj.CollapseAtOutport;
            res.generatedOn = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss'));
            res.outport      = TraceEngine.portStruct({root});
            res.inports      = TraceEngine.portStruct([ordered(:); extra(:)]);
            res.derivedFrom  = TraceEngine.portStruct(sort(keys(derivedFrom)'));
            res.localBlocks  = TraceEngine.blockStruct(sort(keys(localBlocks)'));
            res.opaqueBlocks = sort(keys(opaqueBlocks)');
            res.delayBlocks  = sort(keys(delayBlocks)');
            res.warnings     = unique(warnings(:));

            obj.Result = res;
        end

        function results = traceAllOutports(obj, scope)
            %TRACEALLOUTPORTS Trace every Outport at SCOPE (default: current).
            %   Returns a struct array, one entry per outport. This is the
            %   entry point for the combined workflow: with collapse on,
            %   each outport is described by its own incremental logic plus
            %   the outports it reuses, so a requirement check never has to
            %   re-verify shared upstream logic.
            obj.assertAttached();
            if nargin > 1 && ~isempty(scope)
                obj.Scope = char(scope);
            end
            outports = obj.scopeOutports();
            if isempty(outports)
                error('TraceEngine:noOutports', ...
                    'No Outport blocks directly inside: %s', obj.effectiveScope());
            end
            results = repmat(obj.traceOutport(outports{1}), 1, numel(outports));
            for i = 2:numel(outports)
                results(i) = obj.traceOutport(outports{i});
            end
            obj.Result = results(end);
        end

        %% ---------------- highlighting ------------------------------- %%

        function hilite(obj)
            %HILITE Colour the last trace in the model.
            %   Local logic (the outport's own incremental blocks) in
            %   orange, collapsed sibling outports in cyan. Click a cyan
            %   outport and trace it to expand that branch. With
            %   FadeOthers on, everything else is greyed out so the slice
            %   reads at a glance.
            obj.assertResult();
            obj.clearHilite();
            TraceEngine.registerSchemes();

            local = {obj.Result.localBlocks.path}';
            refs  = TraceEngine.pathsOf(obj.Result.derivedFrom);

            % Fade runs first. HiliteAncestors also colours the subsystems
            % containing a block, so painting the slice afterwards lifts
            % the fade back off the path down to it.
            faded = {};
            if obj.FadeOthers
                faded = obj.fadeOutside([local(:); refs(:)]);
            end

            TraceEngine.applyHilite(local, 'user1');
            TraceEngine.applyHilite(refs,  'user2');
            obj.Hilited = [faded(:); local(:); refs(:)];

            % Bring the traced outport's system to the front so the result
            % is visible without hunting for the right window.
            open_system(obj.Result.scope);
        end

        function clearHilite(obj)
            %CLEARHILITE Remove colouring applied by hilite().
            if isempty(obj.Hilited)
                return
            end
            TraceEngine.applyHilite(obj.Hilited, 'none');
            obj.Hilited = {};
        end

        %% ---------------- export ------------------------------------- %%

        function [jsonFile, csvFile] = exportTrace(obj, outDir, results)
            %EXPORTTRACE Write the trace to JSON (+ block CSV) for tool 2.
            %   [jsonFile, csvFile] = exportTrace(obj, outDir)
            %   [jsonFile, csvFile] = exportTrace(obj, outDir, results)
            %   RESULTS defaults to the last trace; pass the struct array
            %   from traceAllOutports to export a whole interface at once.
            if nargin < 3 || isempty(results)
                obj.assertResult();
                results = obj.Result;
            end
            if nargin < 2 || isempty(outDir)
                outDir = pwd;
            end
            if ~isfolder(outDir)
                mkdir(outDir);
            end

            payload = struct();
            payload.model       = results(1).model;
            payload.scope       = results(1).scope;
            payload.collapse    = results(1).collapse;
            payload.generatedOn = results(1).generatedOn;
            payload.outports    = TraceEngine.jsonReady(results);

            stem = matlab.lang.makeValidName(results(1).model);
            jsonFile = fullfile(outDir, [stem '_logic_trace.json']);
            fid = fopen(jsonFile, 'w');
            if fid == -1
                error('TraceEngine:cannotWrite', ...
                    'Cannot write file: %s', jsonFile);
            end
            closer = onCleanup(@() fclose(fid)); %#ok<NASGU>
            fwrite(fid, jsonencode(payload, 'PrettyPrint', true));
            clear closer

            csvFile = fullfile(outDir, [stem '_logic_trace.csv']);
            writetable(TraceEngine.summaryTable(results), csvFile);
        end

        function txt = summary(obj, res)
            %SUMMARY Human-readable one-outport summary (for the GUI log).
            if nargin < 2 || isempty(res)
                obj.assertResult();
                res = obj.Result;
            end
            lines = {sprintf('%s  (port %d)', ...
                TraceEngine.portLabel(res.outport.path), res.outport.port)};
            lines{end+1} = sprintf('  inputs      : %s', ...
                TraceEngine.labelList(res.inports));
            lines{end+1} = sprintf('  derived from: %s', ...
                TraceEngine.labelList(res.derivedFrom));
            lines{end+1} = sprintf('  local blocks: %d', numel(res.localBlocks));
            if ~isempty(res.opaqueBlocks)
                lines{end+1} = sprintf('  opaque      : %d (contents not walkable)', ...
                    numel(res.opaqueBlocks));
            end
            if ~isempty(res.delayBlocks)
                lines{end+1} = sprintf('  delayed     : %d (state / unit delay)', ...
                    numel(res.delayBlocks));
            end
            for i = 1:numel(res.warnings)
                lines{end+1} = ['  WARNING: ' res.warnings{i}]; %#ok<AGROW>
            end
            txt = lines(:);
        end

        function delete(obj)
            obj.clearHilite();
        end
    end

    %% ---------------- internals -------------------------------------- %%

    methods (Access = private)
        function assertAttached(obj)
            if isempty(obj.Graph) || ~bdIsLoaded(obj.Model)
                error('TraceEngine:notAttached', ...
                    'No model attached. Call attach(model) first.');
            end
        end

        function assertResult(obj)
            if isempty(obj.Result)
                error('TraceEngine:noResult', ...
                    'No trace yet. Call traceOutport() first.');
            end
        end

        function s = effectiveScope(obj)
            s = obj.Scope;
            if isempty(s)
                s = obj.Model;
            end
        end

        function root = resolveOutport(obj, blk)
            if isnumeric(blk)
                blk = getfullname(blk);
            end
            root = char(blk);
            if getSimulinkBlockHandle(root) == -1
                error('TraceEngine:invalidBlock', 'Block not found: %s', root);
            end
            if ~strcmp(get_param(root, 'BlockType'), 'Outport')
                error('TraceEngine:notAnOutport', ...
                    'Not an Outport block: %s', root);
            end
            if ~strcmp(bdroot(root), obj.Model)
                error('TraceEngine:wrongModel', ...
                    'Block belongs to %s, engine is attached to %s.', ...
                    bdroot(root), obj.Model);
            end
        end

        function faded = fadeOutside(obj, sliceBlocks)
            %FADEOUTSIDE Grey out every block under the scope that is not
            %   part of the slice. Only blocks the user can actually see
            %   are touched: library links and masked internals are
            %   read-only and would just throw.
            scope = obj.Result.scope;
            everything = find_system(scope, ...
                'LookUnderMasks', 'none', 'FollowLinks', 'off', ...
                'Type', 'block');
            others = setdiff(everything, [sliceBlocks(:); {scope}]);
            faded = TraceEngine.applyFade(others);
        end

        function bset = boundarySet(~, root, scope)
            % Sibling system-level outports: everything the trace is
            % allowed to collapse at.
            bset = containers.Map('KeyType', 'char', 'ValueType', 'logical');
            siblings = ModelGraph.levelPorts(scope, 'Outport');
            for i = 1:numel(siblings)
                if ~strcmp(siblings{i}, root)
                    bset(siblings{i}) = true;
                end
            end
        end

        function hits = signalOutports(obj, sp, boundary)
            %SIGNALOUTPORTS Boundary outports carrying the exact signal SP.
            %   Only virtual hops are followed - branches, subsystem
            %   in/outports, Goto/From - so every outport reported here
            %   carries the identical value, which is what makes collapsing
            %   sound. A real computation block ends the walk.
            hits = {};
            seen = containers.Map('KeyType', 'double', 'ValueType', 'logical');
            stack = sp;
            while ~isempty(stack)
                s = stack(end);
                stack(end) = [];
                if seen.isKey(s)
                    continue
                end
                seen(s) = true;

                dps = obj.Graph.sinkPorts(s);
                for k = 1:numel(dps)
                    blk = get_param(dps(k), 'Parent');
                    switch get_param(blk, 'BlockType')
                        case 'Outport'
                            if boundary.isKey(blk)
                                hits{end+1} = blk; %#ok<AGROW>
                            else
                                up = obj.Graph.parentOutputPort(blk);
                                if up ~= -1
                                    stack(end+1) = up; %#ok<AGROW>
                                end
                            end
                        case 'Goto'
                            froms = obj.Graph.matchingFroms(blk);
                            for j = 1:numel(froms)
                                ph = get_param(froms{j}, 'PortHandles');
                                if ~isempty(ph.Outport)
                                    stack(end+1) = ph.Outport(1); %#ok<AGROW>
                                end
                            end
                        case 'SubSystem'
                            down = obj.Graph.descendInport(dps(k));
                            if down ~= -1
                                stack(end+1) = down; %#ok<AGROW>
                            end
                        otherwise
                            % Real consumer: the signal is transformed here,
                            % so anything past it is a different value.
                    end
                end
            end
            hits = unique(hits);
        end

        function [next, note] = expandBackward(obj, blk, sp, scope, ...
                localBlocks, reachedIn, opaqueBlocks, delayBlocks)
            % One backward step through BLK. Returns the input port handles
            % to keep walking from. The containers.Map arguments are handle
            % objects, so the accumulated sets are updated in place.
            next = [];
            note = '';
            localBlocks(blk) = true;
            blockType = get_param(blk, 'BlockType');

            switch blockType
                case 'Inport'
                    parent = get_param(blk, 'Parent');
                    if strcmp(parent, scope)
                        reachedIn(blk) = true;
                        return
                    end
                    up = obj.Graph.parentInputPort(blk);
                    if up == -1
                        % Above the scope: a model input reached through a
                        % Goto or Data Store that crosses the boundary.
                        reachedIn(blk) = true;
                        note = sprintf('Trace left scope at model input %s', blk);
                        return
                    end
                    % The enclosing subsystem is part of the slice even when
                    % the walk entered it sideways (via a Goto) instead of
                    % descending through one of its outports.
                    localBlocks(parent) = true;
                    next = up;

                case {'SubSystem', 'ModelReference'}
                    down = -1;
                    if strcmp(blockType, 'SubSystem')
                        down = obj.Graph.descendOutport(sp);
                    end
                    if isequal(down, -1)
                        % Stateflow, MATLAB Function, S-function wrapper or
                        % referenced model: assume every input feeds it.
                        opaqueBlocks(blk) = true;
                        next = obj.Graph.upstreamPorts(blk);
                        return
                    end
                    next = down(:);
                    % DOWN holds the inner Outport blocks' input ports -
                    % several of them when the port is a bus made of Out
                    % Bus Element blocks. Those Outports are never expanded
                    % themselves, so record them here or they would be
                    % missing from the highlighted slice.
                    for i = 1:numel(down)
                        localBlocks(get_param(down(i), 'Parent')) = true;
                    end
                    % Descending bypasses the block's own ports, so the
                    % condition that gates it has to be added explicitly.
                    ph = get_param(blk, 'PortHandles');
                    ctrl = {'Enable', 'Trigger', 'Ifaction', 'Reset'};
                    for i = 1:numel(ctrl)
                        if isfield(ph, ctrl{i})
                            next = [next(:); ph.(ctrl{i})(:)]; %#ok<AGROW>
                        end
                    end

                case 'From'
                    gotos = obj.Graph.matchingGotos(blk);
                    if isempty(gotos)
                        note = sprintf('No Goto found for tag "%s" (%s)', ...
                            get_param(blk, 'GotoTag'), blk);
                        return
                    end
                    next = TraceEngine.inputPortsOf(gotos, localBlocks);

                case 'DataStoreRead'
                    writes = obj.Graph.matchingWrites(blk);
                    if isempty(writes)
                        note = sprintf('No Data Store Write for "%s" (%s)', ...
                            get_param(blk, 'DataStoreName'), blk);
                        return
                    end
                    next = TraceEngine.inputPortsOf(writes, localBlocks);

                case {'UnitDelay', 'Memory', 'Delay', 'DiscreteIntegrator', ...
                        'Integrator', 'DiscreteTransferFcn', 'DiscreteFilter'}
                    % Structural dependency exists but is one step behind in
                    % time; still traced, flagged so a reviewer can tell.
                    delayBlocks(blk) = true;
                    next = obj.Graph.upstreamPorts(blk);

                case {'S-Function', 'M-S-Function'}
                    opaqueBlocks(blk) = true;
                    next = obj.Graph.upstreamPorts(blk);

                otherwise
                    next = obj.Graph.upstreamPorts(blk);
            end
        end
    end

    methods (Static)
        function txt = portLabel(blockPath)
            %PORTLABEL Readable name of an interface port block.
            %   In/Out Bus Element blocks report BlockType Inport/Outport
            %   like any other port, but their block name is auto-generated
            %   (InBusElement1, InBusElement2, ...) and says nothing about
            %   the signal. What identifies them is PortName - the AUTOSAR
            %   port - plus Element, the data element inside the bus. Only
            %   bus element blocks carry PortName, so a missing or empty
            %   one means an ordinary port and the block name is used.
            portName = ModelGraph.busPortName(blockPath);
            if isempty(portName)
                txt = char(get_param(blockPath, 'Name'));
                return
            end
            element = ModelGraph.busElement(blockPath);
            if isempty(element)
                % Whole-bus port: the block passes the bus through.
                txt = portName;
            else
                txt = [portName '.' element];
            end
        end
    end

    methods (Static, Access = private)
        function txt = labelList(portStructArray)
            % Display counterpart of nameList: resolves bus element ports
            % to PortName.Element. Kept separate because nameList feeds the
            % exported CSV, whose columns are a contract with tool 2.
            if isempty(portStructArray)
                txt = '(none)';
                return
            end
            paths = {portStructArray.path};
            labels = cell(size(paths));
            for i = 1:numel(paths)
                labels{i} = TraceEngine.portLabel(paths{i});
            end
            txt = strjoin(labels, ', ');
        end

        function ports = inputPortsOf(blocks, localBlocks)
            ports = [];
            for i = 1:numel(blocks)
                localBlocks(blocks{i}) = true;
                ph = get_param(blocks{i}, 'PortHandles');
                ports = [ports(:); ph.Inport(:)]; %#ok<AGROW>
            end
        end

        function s = portStruct(blockPaths)
            s = struct('name', {}, 'port', {}, 'path', {});
            for i = 1:numel(blockPaths)
                b = blockPaths{i};
                s(end + 1) = struct( ...
                    'name', get_param(b, 'Name'), ...
                    'port', str2double(get_param(b, 'Port')), ...
                    'path', b); %#ok<AGROW>
            end
        end

        function c = jsonReady(results)
            % jsonencode emits a JSON object for a 1x1 struct and an array
            % for everything else, so a one-element list would silently
            % change shape. Cells always encode as arrays.
            c = cell(1, numel(results));
            for i = 1:numel(results)
                e = rmfield(results(i), ...
                    {'model', 'scope', 'collapse', 'generatedOn'});
                e.inports     = TraceEngine.asArray(e.inports);
                e.derivedFrom = TraceEngine.asArray(e.derivedFrom);
                e.localBlocks = TraceEngine.asArray(e.localBlocks);
                c{i} = e;
            end
        end

        function c = asArray(s)
            if isempty(s)
                c = {};
            else
                c = num2cell(s(:)');
            end
        end

        function s = blockStruct(blockPaths)
            s = struct('path', {}, 'type', {});
            for i = 1:numel(blockPaths)
                s(end + 1) = struct( ...
                    'path', blockPaths{i}, ...
                    'type', get_param(blockPaths{i}, 'BlockType')); %#ok<AGROW>
            end
        end

        function p = pathsOf(portStructArray)
            if isempty(portStructArray)
                p = {};
            else
                p = {portStructArray.path}';
            end
        end

        function txt = nameList(portStructArray)
            if isempty(portStructArray)
                txt = '(none)';
            else
                txt = strjoin({portStructArray.name}, ', ');
            end
        end

        function t = summaryTable(results)
            n = numel(results);
            outport    = cell(n, 1);
            inputs     = cell(n, 1);
            derived    = cell(n, 1);
            localCount = zeros(n, 1);
            opaqueCnt  = zeros(n, 1);
            for i = 1:n
                outport{i}    = results(i).outport.name;
                inputs{i}     = TraceEngine.nameList(results(i).inports);
                derived{i}    = TraceEngine.nameList(results(i).derivedFrom);
                localCount(i) = numel(results(i).localBlocks);
                opaqueCnt(i)  = numel(results(i).opaqueBlocks);
            end
            t = table(outport, inputs, derived, localCount, opaqueCnt, ...
                'VariableNames', {'Outport', 'Inputs', 'DerivedFrom', ...
                                  'LocalBlocks', 'OpaqueBlocks'});
        end

        function registerSchemes()
            % user1/user2 are Simulink's user-definable hilite schemes and
            % have to be described before hiliting with them.
            %
            % Both go in ONE call: HiliteAncestorsData is a structure array
            % holding the whole set, so assigning it twice with a scalar
            % struct drops the scheme registered first. An unregistered
            % user scheme falls back to its documented default - black
            % outline, white fill - which reads as no highlight at all.
            schemes = [ ...
                struct('HiliteType', 'user1', ...
                       'ForegroundColor', 'black', ...
                       'BackgroundColor', 'orange'), ...
                struct('HiliteType', 'user2', ...
                       'ForegroundColor', 'black', ...
                       'BackgroundColor', 'cyan')];
            set_param(0, 'HiliteAncestorsData', schemes);
        end

        function faded = applyFade(blocks)
            %APPLYFADE Grey out BLOCKS with the built-in 'fade' style.
            %   Returns the blocks that took the style, so clearHilite
            %   knows what to restore. hilite_system is deliberately not
            %   used as a fallback here - it opens a window per block, and
            %   fading covers most of the model.
            faded = {};
            if isempty(blocks)
                return
            end
            ok = false(numel(blocks), 1);
            for i = 1:numel(blocks)
                try
                    set_param(blocks{i}, 'HiliteAncestors', 'fade');
                    ok(i) = true;
                catch
                    % A release that does not know 'fade' rejects the very
                    % first block; give up rather than repeat the failure
                    % for every remaining one. Later failures are just
                    % read-only library blocks - skip those individually.
                    if i == 1
                        return
                    end
                end
            end
            faded = blocks(ok);
        end

        function applyHilite(blocks, scheme)
            % set_param is preferred over hilite_system: hilite_system opens
            % a window for every containing subsystem, which is unusable on
            % a slice spanning a deep hierarchy.
            if isempty(blocks)
                return
            end
            alive = cellfun(@(b) getSimulinkBlockHandle(b) ~= -1, blocks);
            blocks = blocks(alive);
            try
                for i = 1:numel(blocks)
                    set_param(blocks{i}, 'HiliteAncestors', scheme);
                end
            catch
                % Some releases expose the schemes only through
                % hilite_system; accept the window spam over no colouring.
                for i = 1:numel(blocks)
                    hilite_system(blocks{i}, scheme);
                end
            end
        end
    end
end
