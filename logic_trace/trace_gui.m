function fig = trace_gui()
%TRACE_GUI GUI front-end for TraceEngine (outport-to-input logic tracing).
%   fig = trace_gui() opens the tool window.
%
%   Workflow:
%     1. Open a Simulink model, press "Refresh" and pick it in the Model
%        list. Scope defaults to the model root; press "Use current
%        system" if the interface you care about sits inside a subsystem
%        (e.g. mymodel/EVCC_SWC).
%     2. Pick an outport from the list.
%     3. "Trace" walks back to the inputs and colours the model: orange =
%        this outport's own logic, cyan = a sibling outport it is derived
%        from (only with "Collapse at sibling outports" ticked). With
%        "Fade unrelated blocks" ticked everything else is greyed out.
%     4. "Trace All" does the same for every outport at the scope level -
%        that is the whole interface in one pass.
%     5. "Export" writes JSON + CSV for the ARXML requirement check.
%
%   Requires Simulink only. See README.md.

engine = TraceEngine();
lastResults = struct([]);

fig = uifigure('Name', 'Logic Trace (outport -> inputs)', ...
    'Position', [100 100 620 560]);

gl = uigridlayout(fig, [8 4]);
gl.RowHeight = {26, 26, 22, '1x', 30, 24, 30, '1.1x'};
gl.ColumnWidth = {'1x', '1x', '1x', '1x'};
gl.Padding = [10 10 10 10];
gl.RowSpacing = 8;

lblModel = uilabel(gl, 'Text', 'Model:');
lblModel.Layout.Row = 1;
lblModel.Layout.Column = 1;

ddModel = uidropdown(gl, 'Items', {'(no model loaded)'}, ...
    'ItemsData', {''}, 'ValueChangedFcn', @onModelChanged);
ddModel.Layout.Row = 1;
ddModel.Layout.Column = [2 3];

btnRefresh = uibutton(gl, 'Text', 'Refresh', ...
    'Tooltip', 'Re-read the list of loaded Simulink models', ...
    'ButtonPushedFcn', @onRefresh);
btnRefresh.Layout.Row = 1;
btnRefresh.Layout.Column = 4;

lblScope = uilabel(gl, 'Text', 'Scope:');
lblScope.Layout.Row = 2;
lblScope.Layout.Column = 1;

edtScope = uieditfield(gl, 'text', ...
    'Tooltip', ['System whose Inport/Outport blocks count as the ' ...
                'system interface, e.g. mymodel or mymodel/EVCC_SWC'], ...
    'ValueChangedFcn', @onScopeChanged);
edtScope.Layout.Row = 2;
edtScope.Layout.Column = [2 3];

btnScope = uibutton(gl, 'Text', 'Use current system', ...
    'Tooltip', 'Take the subsystem currently open in the Simulink editor', ...
    'ButtonPushedFcn', @onUseCurrentSystem);
btnScope.Layout.Row = 2;
btnScope.Layout.Column = 4;

lblList = uilabel(gl, 'Text', 'Outports at scope level:');
lblList.Layout.Row = 3;
lblList.Layout.Column = [1 4];

lstOut = uilistbox(gl, 'Items', {}, 'ItemsData', {}, 'Multiselect', 'off');
lstOut.Layout.Row = 4;
lstOut.Layout.Column = [1 4];

chkCollapse = uicheckbox(gl, 'Text', 'Collapse at sibling outports', ...
    'Value', true, ...
    'Tooltip', ['Stop when a signal is already exposed on another ' ...
                'outport and report "derived from" instead of ' ...
                're-tracing that logic']);
chkCollapse.Layout.Row = 5;
chkCollapse.Layout.Column = [1 2];

btnTrace = uibutton(gl, 'Text', 'Trace', ...
    'Tooltip', 'Trace the selected outport back to the inputs', ...
    'ButtonPushedFcn', @onTrace);
btnTrace.Layout.Row = 5;
btnTrace.Layout.Column = 3;

btnTraceAll = uibutton(gl, 'Text', 'Trace All', ...
    'Tooltip', 'Trace every outport at the scope level', ...
    'ButtonPushedFcn', @onTraceAll);
btnTraceAll.Layout.Row = 5;
btnTraceAll.Layout.Column = 4;

chkFade = uicheckbox(gl, 'Text', 'Fade unrelated blocks', ...
    'Value', true, ...
    'Tooltip', ['Grey out everything outside the slice so the traced ' ...
                'logic stands out. Slower on a large model.'], ...
    'ValueChangedFcn', @onFadeChanged);
chkFade.Layout.Row = 6;
chkFade.Layout.Column = [1 4];

btnClear = uibutton(gl, 'Text', 'Clear highlight', ...
    'ButtonPushedFcn', @onClear);
btnClear.Layout.Row = 7;
btnClear.Layout.Column = 1;

btnExport = uibutton(gl, 'Text', 'Export (JSON + CSV)', ...
    'Tooltip', 'Write the last trace for the ARXML requirement check', ...
    'ButtonPushedFcn', @onExport);
btnExport.Layout.Row = 7;
btnExport.Layout.Column = [2 4];

% Value must be a char vector or a 1-D cell array of char vectors; the
% documented default is {''} - an empty {} is rejected on some releases.
txtLog = uitextarea(gl, 'Editable', 'off', 'Value', {''});
txtLog.Layout.Row = 8;
txtLog.Layout.Column = [1 4];

% Kept as a cell array: concatenating mixed component classes into one
% array is not guaranteed to work across releases.
allControls = {btnRefresh, btnScope, btnTrace, btnTraceAll, btnClear, ...
               btnExport, ddModel, edtScope, lstOut, chkCollapse, chkFade};

% CloseRequestFcn is attached last so a half-built window can still be
% closed with the default handler if construction above fails.
fig.CloseRequestFcn = @onClose;

logMsg('Ready. Open a model, press Refresh, pick an outport.');
guarded(@() refreshModels(true));

%% ------------------------------------------------------------------ %%
%  Callbacks
%% ------------------------------------------------------------------ %%

    function onRefresh(~, ~)
        guarded(@() refreshModels(true));
    end

    function onModelChanged(~, ~)
        guarded(@() attachModel(ddModel.Value, ''));
    end

    function onScopeChanged(~, ~)
        guarded(@() applyScope(strtrim(edtScope.Value)));
    end

    function onUseCurrentSystem(~, ~)
        guarded(@() useCurrentSystem());
    end

    function onTrace(~, ~)
        guarded(@() doTrace());
    end

    function onTraceAll(~, ~)
        guarded(@() doTraceAll());
    end

    function onFadeChanged(~, ~)
        guarded(@() doFade());
    end

    function onClear(~, ~)
        guarded(@() doClear());
    end

    function onExport(~, ~)
        guarded(@() doExport());
    end

    function onClose(~, ~)
        % Closing must always succeed, otherwise the window becomes
        % impossible to close from the UI.
        try
            if ~isempty(engine) && isvalid(engine)
                engine.clearHilite();
                delete(engine);
            end
        catch
        end
        delete(fig);
    end

%% ------------------------------------------------------------------ %%
%  Actions
%% ------------------------------------------------------------------ %%

    function refreshModels(verbose)
        models = ModelGraph.loadedModels();
        if isempty(models)
            ddModel.Items = {'(no model loaded)'};
            ddModel.ItemsData = {''};
            lstOut.Items = {};
            lstOut.ItemsData = {};
            if verbose
                logMsg('No model loaded. Open a Simulink model first.');
            end
            return
        end

        ddModel.Items = models;
        ddModel.ItemsData = models;

        % Prefer whatever the user is looking at in the editor.
        preferred = currentModel();
        if isempty(preferred) || ~ismember(preferred, models)
            preferred = models{1};
        end
        ddModel.Value = preferred;
        attachModel(preferred, currentSystemUnder(preferred));
    end

    function attachModel(model, scope)
        if isempty(model)
            return
        end
        engine.clearHilite();
        engine.attach(model);
        if isempty(scope)
            scope = model;
        end
        applyScope(scope);
        logMsg(['Attached: ' model]);
    end

    function applyScope(scope)
        if isempty(scope)
            return
        end
        if ~strcmp(scope, engine.Model) && getSimulinkBlockHandle(scope) == -1
            error('TraceGui:invalidScope', 'System not found: %s', scope);
        end
        engine.Scope = scope;
        edtScope.Value = scope;
        edtScope.Tooltip = scope;
        refreshOutports();
    end

    function refreshOutports()
        outports = engine.scopeOutports();
        if isempty(outports)
            lstOut.Items = {};
            lstOut.ItemsData = {};
            logMsg(['No Outport block directly inside ' engine.Scope ...
                    '. Pick a different scope.']);
            return
        end
        labels = cell(size(outports));
        for i = 1:numel(outports)
            labels{i} = sprintf('%2d  %s', ...
                str2double(get_param(outports{i}, 'Port')), ...
                oneLine(TraceEngine.portLabel(outports{i})));
        end
        labels = disambiguate(labels, outports);
        lstOut.Items = labels;
        lstOut.ItemsData = outports;
        lstOut.Value = outports{1};
        logMsg(sprintf('%d outport(s) at %s', numel(outports), engine.Scope));
    end

    function useCurrentSystem()
        sys = '';
        try
            sys = gcs;
        catch
        end
        if isempty(sys)
            logMsg('No system open in the Simulink editor.');
            return
        end
        model = bdroot(sys);
        if ~strcmp(model, engine.Model)
            if ~ismember(model, ddModel.ItemsData)
                refreshModels(false);
            end
            ddModel.Value = model;
            attachModel(model, sys);
            return
        end
        applyScope(sys);
    end

    function doTrace()
        block = selectedOutport();
        setBusy(true);
        restorer = onCleanup(@() setBusy(false)); %#ok<NASGU>
        engine.CollapseAtOutport = chkCollapse.Value;
        engine.FadeOthers = chkFade.Value;
        res = engine.traceOutport(block);
        lastResults = res;
        engine.hilite();
        logLines(engine.summary(res));
    end

    function doTraceAll()
        setBusy(true);
        restorer = onCleanup(@() setBusy(false)); %#ok<NASGU>
        engine.CollapseAtOutport = chkCollapse.Value;
        engine.clearHilite();
        results = engine.traceAllOutports();
        lastResults = results;
        logMsg(sprintf('--- traced %d outport(s) ---', numel(results)));
        for i = 1:numel(results)
            logLines(engine.summary(results(i)));
        end
    end

    function doFade()
        engine.FadeOthers = chkFade.Value;
        % Repaint a live single-outport highlight so the toggle is visible
        % straight away. Trace All never highlights, so there is nothing to
        % repaint after one.
        if isscalar(lastResults)
            setBusy(true);
            restorer = onCleanup(@() setBusy(false)); %#ok<NASGU>
            engine.hilite();
        end
        if chkFade.Value
            logMsg('Fading unrelated blocks.');
        else
            logMsg('Fade off.');
        end
    end

    function doClear()
        engine.clearHilite();
        logMsg('Highlight cleared.');
    end

    function doExport()
        if isempty(lastResults)
            error('TraceGui:noResult', 'Nothing to export. Trace first.');
        end
        outDir = uigetdir(pwd, 'Select export folder');
        restoreFocus();   % uigetdir sends the uifigure behind before R2025a
        if isequal(outDir, 0)
            logMsg('Export cancelled.');
            return
        end
        setBusy(true);
        restorer = onCleanup(@() setBusy(false)); %#ok<NASGU>
        [jsonFile, csvFile] = engine.exportTrace(outDir, lastResults);
        logMsg(['Exported: ' jsonFile]);
        logMsg(['Exported: ' csvFile]);
    end

%% ------------------------------------------------------------------ %%
%  Helpers
%% ------------------------------------------------------------------ %%

    function labels = disambiguate(labels, blocks)
        % Several Out Bus Element blocks may select the same element of the
        % same port, which collapses their labels into one. Fall back to
        % the block name for those so the list stays one row per block.
        [~, ~, group] = unique(labels, 'stable');
        counts = accumarray(group(:), 1);
        for i = 1:numel(labels)
            if counts(group(i)) > 1
                labels{i} = sprintf('%s  [%s]', labels{i}, ...
                    oneLine(get_param(blocks{i}, 'Name')));
            end
        end
    end

    function block = selectedOutport()
        block = lstOut.Value;
        if isempty(block)
            error('TraceGui:noSelection', ...
                'No outport selected. Pick one from the list.');
        end
        if iscell(block)
            block = block{1};
        end
    end

    function m = currentModel()
        m = '';
        try
            sys = gcs;
        catch
            return
        end
        if ~isempty(sys) && bdIsLoaded(bdroot(sys))
            m = bdroot(sys);
        end
    end

    function s = currentSystemUnder(model)
        % Only use the open subsystem as scope when it belongs to MODEL,
        % otherwise the editor is showing something unrelated.
        s = '';
        try
            sys = gcs;
        catch
            return
        end
        if ~isempty(sys) && strcmp(bdroot(sys), model)
            s = sys;
        end
    end

    function guarded(fcn)
        % Every callback goes through here so an error surfaces in the log
        % and in an alert instead of only in the command window.
        try
            fcn();
        catch err
            logMsg(['ERROR: ' err.message]);
            try
                uialert(fig, err.message, 'Logic Trace');
            catch
            end
        end
    end

    function setBusy(tf)
        if ~isvalid(fig)
            return
        end
        if tf
            state = 'off';
        else
            state = 'on';
        end
        for i = 1:numel(allControls)
            allControls{i}.Enable = state;
        end
        drawnow
    end

    function restoreFocus()
        % Bring the app back in front after a native modal dialog.
        try
            focus(fig);            % R2024b+
        catch
            try
                figure(fig);       % R2020b+
            catch
                fig.Visible = 'off';
                fig.Visible = 'on';
            end
        end
    end

    function logLines(lines)
        % The log grows downwards from the newest entry, so a multi-line
        % block has to be pushed in reverse to read top-to-bottom.
        for i = numel(lines):-1:1
            logMsg(lines{i});
        end
    end

    function logMsg(msg)
        entry = sprintf('[%s] %s', ...
            char(datetime('now', 'Format', 'HH:mm:ss')), oneLine(msg));
        old = txtLog.Value;
        if ~iscell(old)
            old = cellstr(old);    % a char value would be split per row
        end
        lines = [{entry}; old(:)];
        if numel(lines) > 300
            lines = lines(1:300);
        end
        txtLog.Value = lines;
        drawnow
    end

    function s = oneLine(s)
        % Block names may contain newlines; they break single-line
        % components and make the log unreadable.
        s = char(s);
        s = strrep(strrep(s, sprintf('\n'), ' '), sprintf('\r'), ' ');
    end
end
