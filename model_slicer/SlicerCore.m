classdef SlicerCore < handle
    %SLICERCORE Headless wrapper around slslicer for block dependency tracing.
    %   Wraps the Simulink Check Model Slicer (slslicer) to trace the
    %   upstream, downstream, or bidirectional dependencies of a block and
    %   to export the port information of the resulting slice for
    %   downstream tools (requirement tracing against ARXML).
    %
    %   Headless usage (no GUI):
    %       core = SlicerCore();
    %       core.trace('mymodel/Controller/Sum1', 'upstream');
    %       core.exportPorts('C:\work\slice_export');
    %       core.clearTrace();
    %       delete(core);
    %
    %   Requires: Simulink, Simulink Check (provides slslicer).
    %
    %   Note: the slslicer object API surface differs slightly between
    %   releases. This class targets R2021a+. If a method call fails on
    %   your release, check "doc slslicer" and adjust trace()/exportPorts().

    properties (SetAccess = private)
        Model      char = ''   % model the active slicer is attached to
        StartBlock char = ''   % full path of the last starting block
        Direction  char = ''   % 'upstream' | 'downstream' | 'bidirectional'
        Slicer     = []        % slslicer object (empty when no active trace)
    end

    properties
        % Slice highlight color. slslicer only accepts the single-letter
        % codes 'R' (red), 'G' (green), 'B' (blue); red stands out most
        % against the faded, unrelated blocks. Applied on the next trace().
        HighlightColor char = 'R'
    end

    methods
        function set.HighlightColor(obj, val)
            obj.HighlightColor = validatestring(upper(char(val)), ...
                {'R', 'G', 'B'});
        end

        function trace(obj, block, direction)
            %TRACE Highlight the dependency slice of BLOCK in DIRECTION.
            %   trace(obj, block, direction)
            %   block     - full block path (e.g. gcb) or block handle
            %   direction - 'upstream' | 'downstream' | 'bidirectional'
            narginchk(3, 3);
            direction = validatestring(direction, ...
                {'upstream', 'downstream', 'bidirectional'});
            SlicerCore.assertSlicerAvailable();

            if isnumeric(block)
                block = getfullname(block);
            end
            block = char(block);
            if getSimulinkBlockHandle(block) == -1
                error('SlicerCore:invalidBlock', ...
                    'Block not found: %s', block);
            end
            model = bdroot(block);

            % Tear down any previous slice first. Also covers switching to
            % a different model between traces.
            obj.clearTrace();

            opts = slsliceroptions;
            opts.SignalPropagation = direction;
            obj.Slicer = slslicer(model, opts);
            obj.Slicer.activate;
            obj.Slicer.addStartingPoint(block);
            try
                obj.Slicer.Color = obj.HighlightColor;
            catch
                % Older releases may not expose Color; keep the default
                % scheme rather than failing the whole trace.
            end
            try
                obj.Slicer.highlight;
            catch
                % Some releases refresh highlighting automatically when a
                % starting point is added; an explicit call may not exist.
            end

            obj.Model = model;
            obj.StartBlock = block;
            obj.Direction = direction;
        end

        function clearTrace(obj)
            %CLEARTRACE Terminate the active slice and restore the model UI.
            if ~isempty(obj.Slicer)
                try
                    obj.Slicer.terminate;
                catch
                    % Model may already be closed; nothing left to restore.
                end
                obj.Slicer = [];
            end
            obj.Model = '';
            obj.StartBlock = '';
            obj.Direction = '';
        end

        function [info, jsonFile, csvFile] = exportPorts(obj, outDir)
            %EXPORTPORTS Export port info of the current slice to JSON + CSV.
            %   [info, jsonFile, csvFile] = exportPorts(obj, outDir)
            %   Generates a temporary sliced model from the active trace,
            %   enumerates its blocks and root-level Inport/Outport blocks,
            %   and writes <model>_slice_ports.json and
            %   <model>_slice_blocks.csv into OUTDIR (default: pwd).
            %
            %   The JSON file is the hand-off contract for the downstream
            %   requirement-tracing tool (see README.md).
            if isempty(obj.Slicer)
                error('SlicerCore:noActiveTrace', ...
                    'No active trace. Run trace() before exporting.');
            end
            if nargin < 2 || isempty(outDir)
                outDir = pwd;
            end
            if ~isfolder(outDir)
                mkdir(outDir);
            end

            slicedName = matlab.lang.makeValidName([obj.Model '_slice_tmp']);
            if bdIsLoaded(slicedName)
                close_system(slicedName, 0);
            end
            obj.Slicer.slice(slicedName);
            cleaner = onCleanup(@() SlicerCore.closeQuiet(slicedName)); %#ok<NASGU>

            rootIn  = find_system(slicedName, 'SearchDepth', 1, ...
                'BlockType', 'Inport');
            rootOut = find_system(slicedName, 'SearchDepth', 1, ...
                'BlockType', 'Outport');
            allBlocks = find_system(slicedName, ...
                'LookUnderMasks', 'all', 'FollowLinks', 'on', ...
                'Type', 'Block');

            info = struct();
            info.model       = obj.Model;
            info.startBlock  = obj.StartBlock;
            info.direction   = obj.Direction;
            info.generatedOn = char(datetime('now', ...
                'Format', 'yyyy-MM-dd HH:mm:ss'));
            info.rootInports  = SlicerCore.portStructs(rootIn,  slicedName, obj.Model);
            info.rootOutports = SlicerCore.portStructs(rootOut, slicedName, obj.Model);
            info.blocks       = SlicerCore.blockStructs(allBlocks, slicedName, obj.Model);

            jsonFile = fullfile(outDir, [obj.Model '_slice_ports.json']);
            fid = fopen(jsonFile, 'w');
            if fid == -1
                error('SlicerCore:cannotWrite', ...
                    'Cannot write file: %s', jsonFile);
            end
            fwrite(fid, jsonencode(info, 'PrettyPrint', true));
            fclose(fid);

            csvFile = fullfile(outDir, [obj.Model '_slice_blocks.csv']);
            blockTable = struct2table(info.blocks, 'AsArray', true);
            writetable(blockTable, csvFile);
        end

        function delete(obj)
            obj.clearTrace();
        end
    end

    methods (Static, Access = private)
        function assertSlicerAvailable()
            if isempty(which('slslicer'))
                error('SlicerCore:noSimulinkCheck', ...
                    ['slslicer not found. Model Slicer requires the ' ...
                     'Simulink Check product. Check your installation ' ...
                     'and license.']);
            end
        end

        function closeQuiet(model)
            try
                if bdIsLoaded(model)
                    close_system(model, 0);
                end
            catch
                % Best effort: leave the temporary model open rather than
                % masking the original error with a cleanup failure.
            end
        end

        function s = portStructs(blockPaths, slicedName, origModel)
            % Root-level Inport/Outport blocks of the sliced model. Paths
            % are mapped back onto the original model name so downstream
            % tools refer to blocks that exist in the real model.
            s = struct('name', {}, 'port', {}, 'path', {});
            for i = 1:numel(blockPaths)
                b = blockPaths{i};
                s(end+1) = struct( ...
                    'name', get_param(b, 'Name'), ...
                    'port', str2double(get_param(b, 'Port')), ...
                    'path', SlicerCore.remapPath(b, slicedName, origModel)); %#ok<AGROW>
            end
        end

        function s = blockStructs(blockPaths, slicedName, origModel)
            s = struct('path', {}, 'type', {});
            for i = 1:numel(blockPaths)
                b = blockPaths{i};
                s(end+1) = struct( ...
                    'path', SlicerCore.remapPath(b, slicedName, origModel), ...
                    'type', get_param(b, 'BlockType')); %#ok<AGROW>
            end
        end

        function p = remapPath(path, slicedName, origModel)
            p = regexprep(path, ...
                ['^' regexptranslate('escape', slicedName)], origModel);
        end
    end
end
