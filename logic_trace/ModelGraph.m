classdef ModelGraph < handle
    %MODELGRAPH Static signal connectivity of a loaded Simulink model.
    %   Answers "what drives this port" and "where does this signal go"
    %   from the saved model structure only: no model compile, no Simulink
    %   Check license. Subsystem hierarchy, Goto/From pairs and Data Store
    %   Read/Write pairs are resolved. Anything that cannot be walked
    %   structurally (Stateflow, MATLAB Function, S-functions, referenced
    %   models) is reported as opaque so the caller can over-approximate
    %   rather than silently drop a dependency.
    %
    %   Usage:
    %       g  = ModelGraph('mymodel');
    %       sp = g.sourcePort(inputPortHandle);    % who drives this input
    %       dp = g.sinkPorts(outputPortHandle);    % every branch destination
    %
    %   All port arguments and return values are Simulink port handles
    %   (doubles); -1 means "not connected / does not exist".

    properties (SetAccess = private)
        Model char = ''
    end

    properties (Access = private)
        % Tag/name indexes are built once: Goto-From and DataStore pairs
        % are the only non-line edges, and resolving them per lookup with
        % find_system would re-scan the whole model on every hop.
        GotoByTag
        FromByTag
        WriteByName
        ReadByName
    end

    methods
        function obj = ModelGraph(model)
            if isnumeric(model)
                model = getfullname(model);
            end
            obj.Model = char(bdroot(model));
            if ~bdIsLoaded(obj.Model)
                error('ModelGraph:notLoaded', ...
                    'Model is not loaded: %s', obj.Model);
            end
            obj.GotoByTag   = ModelGraph.indexBy(obj.Model, 'Goto',           'GotoTag');
            obj.FromByTag   = ModelGraph.indexBy(obj.Model, 'From',           'GotoTag');
            obj.WriteByName = ModelGraph.indexBy(obj.Model, 'DataStoreWrite', 'DataStoreName');
            obj.ReadByName  = ModelGraph.indexBy(obj.Model, 'DataStoreRead',  'DataStoreName');
        end

        %% ---------------- line-level primitives ---------------------- %%

        function sp = sourcePort(~, ih)
            %SOURCEPORT Output port handle driving input port IH (-1 if none).
            sp = -1;
            ln = get_param(ih, 'Line');
            if isempty(ln) || ln == -1
                return
            end
            src = get_param(ln, 'SrcPortHandle');
            if ~isempty(src) && src ~= -1
                sp = src;
            end
        end

        function dps = sinkPorts(~, sp)
            %SINKPORTS Every input port handle fed by output port SP.
            %   Branches included; the trunk of a branched line carries
            %   DstPortHandle == -1 and holds the real destinations in
            %   LineChildren, so both have to be walked.
            dps = [];
            ln = get_param(sp, 'Line');
            if isempty(ln) || ln == -1
                return
            end
            dps = ModelGraph.lineDestinations(ln);
        end

        function ports = upstreamPorts(~, blk)
            %UPSTREAMPORTS Data + control input ports of BLK.
            %   Enable/Trigger/Ifaction/Reset are dependencies too: they
            %   decide whether the block produces a value at all.
            ph = get_param(blk, 'PortHandles');
            ports = ph.Inport(:);
            ctrl = {'Enable', 'Trigger', 'Ifaction', 'Reset'};
            for i = 1:numel(ctrl)
                if isfield(ph, ctrl{i})
                    ports = [ports; ph.(ctrl{i})(:)]; %#ok<AGROW>
                end
            end
        end

        %% ---------------- hierarchy crossing ------------------------- %%

        function ihs = descendOutport(obj, sp)
            %DESCENDOUTPORT Input ports of the inner Outport blocks behind
            %   a SubSystem output port SP. -1 when the subsystem cannot be
            %   walked into (Stateflow chart, MATLAB Function, masked
            %   S-function, ...) - the caller must then treat it as opaque.
            %
            %   A bus port built from Out Bus Element blocks has one block
            %   per element, all sharing the same port number, so this
            %   returns a vector: every element contributes to the value on
            %   that port and dropping any of them would lose a dependency.
            ihs = -1;
            blk = get_param(sp, 'Parent');
            n = obj.portIndex(sp, 'Outport');
            if n < 1
                return
            end
            inner = obj.innerBlocks(blk, 'Outport', n);
            ports = [];
            for i = 1:numel(inner)
                ph = get_param(inner{i}, 'PortHandles');
                if ~isempty(ph.Inport)
                    ports(end + 1, 1) = ph.Inport(1); %#ok<AGROW>
                end
            end
            if ~isempty(ports)
                ihs = ports;
            end
        end

        function op = descendInport(obj, dp)
            %DESCENDINPORT Output port of the inner Inport block behind a
            %   SubSystem input port DP (-1 when not walkable).
            %
            %   Only a port that passes its signal through unchanged is
            %   walked. An In Bus Element block selecting one element out
            %   of a bus is a transformation, not a virtual hop - the
            %   element is not the same value as the bus. The caller uses
            %   this walk to prove two points carry an identical signal, so
            %   descending there would make a collapse unsound.
            op = -1;
            blk = get_param(dp, 'Parent');
            n = obj.portIndex(dp, 'Inport');
            if n < 1
                return
            end
            inner = obj.innerBlocks(blk, 'Inport', n);
            if numel(inner) ~= 1
                % No inner port at all (opaque), or several bus element
                % blocks splitting the port into individual elements.
                return
            end
            if ~isempty(ModelGraph.busElement(inner{1}))
                return
            end
            ph = get_param(inner{1}, 'PortHandles');
            if ~isempty(ph.Outport)
                op = ph.Outport(1);
            end
        end

        function ip = parentInputPort(~, inportBlk)
            %PARENTINPUTPORT SubSystem input port feeding INPORTBLK.
            %   -1 when the Inport sits directly in a model (a real model
            %   input, nothing above it).
            ip = -1;
            parent = get_param(inportBlk, 'Parent');
            if strcmp(get_param(parent, 'Type'), 'block_diagram')
                return
            end
            n = str2double(get_param(inportBlk, 'Port'));
            ph = get_param(parent, 'PortHandles');
            if n >= 1 && n <= numel(ph.Inport)
                ip = ph.Inport(n);
            end
        end

        function op = parentOutputPort(~, outportBlk)
            %PARENTOUTPUTPORT SubSystem output port fed by OUTPORTBLK (-1 at
            %   model level).
            op = -1;
            parent = get_param(outportBlk, 'Parent');
            if strcmp(get_param(parent, 'Type'), 'block_diagram')
                return
            end
            n = str2double(get_param(outportBlk, 'Port'));
            ph = get_param(parent, 'PortHandles');
            if n >= 1 && n <= numel(ph.Outport)
                op = ph.Outport(n);
            end
        end

        %% ---------------- non-line edges ----------------------------- %%

        function gotos = matchingGotos(obj, fromBlk)
            %MATCHINGGOTOS Goto blocks feeding FROMBLK.
            gotos = obj.lookupPeers(obj.GotoByTag, fromBlk, 'GotoTag');
        end

        function froms = matchingFroms(obj, gotoBlk)
            %MATCHINGFROMS From blocks fed by GOTOBLK.
            froms = obj.lookupPeers(obj.FromByTag, gotoBlk, 'GotoTag');
        end

        function writes = matchingWrites(obj, readBlk)
            %MATCHINGWRITES Data Store Write blocks feeding READBLK.
            writes = obj.lookupPeers(obj.WriteByName, readBlk, 'DataStoreName');
        end

        function reads = matchingReads(obj, writeBlk)
            %MATCHINGREADS Data Store Read blocks fed by WRITEBLK.
            reads = obj.lookupPeers(obj.ReadByName, writeBlk, 'DataStoreName');
        end

        %% ---------------- queries ------------------------------------ %%

        function n = portIndex(~, ph, field)
            %PORTINDEX 1-based index of port handle PH within its block's
            %   FIELD port list ('Inport' | 'Outport'). -1 when not found.
            blk = get_param(ph, 'Parent');
            handles = get_param(blk, 'PortHandles');
            n = find(handles.(field) == ph, 1);
            if isempty(n)
                n = -1;
            end
        end

        function b = innerBlocks(~, subsysPath, blockType, portNum)
            %INNERBLOCKS Immediate child Inport/Outport blocks of
            %   SUBSYSPATH carrying the given port number. Empty when the
            %   subsystem has no such child, which is how Stateflow charts,
            %   MATLAB Function blocks and S-function wrappers are detected
            %   as opaque. A bus port made of In/Out Bus Element blocks
            %   yields one entry per element of that port.
            b = find_system(subsysPath, 'SearchDepth', 1, ...
                'LookUnderMasks', 'all', 'FollowLinks', 'on', ...
                'BlockType', blockType, 'Port', num2str(portNum));
        end
    end

    methods (Static)
        function blocks = levelPorts(scope, blockType)
            %LEVELPORTS Inport/Outport blocks directly inside SCOPE.
            %   These are the system-level interface blocks: the ones that
            %   map onto ARXML ports.
            blocks = find_system(scope, 'SearchDepth', 1, ...
                'LookUnderMasks', 'all', 'FollowLinks', 'on', ...
                'BlockType', blockType);
            blocks = blocks(~strcmp(blocks, scope));
            blocks = ModelGraph.sortByPortNumber(blocks);
        end

        function name = busPortName(blk)
            %BUSPORTNAME PortName of an In/Out Bus Element block.
            %   '' for an ordinary Inport/Outport, which has no such
            %   parameter - that is how a bus element port is recognised.
            %   For AUTOSAR models this is the name of the port itself,
            %   the one that maps onto an ARXML port.
            name = '';
            try
                name = char(get_param(blk, 'PortName'));
            catch
                % Ordinary port block: parameter does not exist.
            end
        end

        function elem = busElement(blk)
            %BUSELEMENT Element path selected by an In/Out Bus Element block.
            %   Dotted for a nested bus ('sensor.temp'). '' both for an
            %   ordinary Inport/Outport and for a bus element port that
            %   passes the whole bus through untouched.
            elem = '';
            try
                elem = char(get_param(blk, 'Element'));
            catch
                % Ordinary port block: parameter does not exist.
            end
        end

        function models = loadedModels()
            %LOADEDMODELS Names of loaded models (libraries excluded).
            models = find_system('SearchDepth', 0, ...
                'type', 'block_diagram', 'BlockDiagramType', 'model');
        end
    end

    methods (Access = private)
        function peers = lookupPeers(~, map, blk, paramName)
            % Resolve a tag/name based pair. A local Goto tag only reaches
            % the same subsystem level, so a same-level match wins; scoped
            % and global tags fall back to the model-wide list.
            peers = {};
            key = get_param(blk, paramName);
            if ~map.isKey(key)
                return
            end
            peers = map(key);
            if numel(peers) > 1
                parent = get_param(blk, 'Parent');
                same = peers(cellfun( ...
                    @(p) strcmp(get_param(p, 'Parent'), parent), peers));
                if ~isempty(same)
                    peers = same;
                end
            end
        end
    end

    methods (Static, Access = private)
        function m = indexBy(model, blockType, paramName)
            m = containers.Map('KeyType', 'char', 'ValueType', 'any');
            blocks = find_system(model, ...
                'LookUnderMasks', 'all', 'FollowLinks', 'on', ...
                'BlockType', blockType);
            for i = 1:numel(blocks)
                key = get_param(blocks{i}, paramName);
                if m.isKey(key)
                    m(key) = [m(key); blocks(i)];
                else
                    m(key) = blocks(i);
                end
            end
        end

        function dps = lineDestinations(ln)
            dps = get_param(ln, 'DstPortHandle');
            dps = dps(dps ~= -1);
            kids = get_param(ln, 'LineChildren');
            for i = 1:numel(kids)
                dps = [dps(:); ModelGraph.lineDestinations(kids(i))]; %#ok<AGROW>
            end
            dps = unique(dps(:));
        end

        function blocks = sortByPortNumber(blocks)
            if isempty(blocks)
                return
            end
            nums = cellfun(@(b) str2double(get_param(b, 'Port')), blocks);
            [~, order] = sort(nums);
            blocks = blocks(order);
        end
    end
end
