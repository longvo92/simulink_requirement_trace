function fig = slicer_gui()
%SLICER_GUI GUI front-end for SlicerCore (Model Slicer block tracing).
%   fig = slicer_gui() opens the tool window.
%
%   Workflow:
%     1. Open a Simulink model and click the block you want to trace.
%     2. Press "Use model selection" (or just press a Trace button - the
%        current selection is picked up automatically). You can also type
%        or paste a block path into the field.
%     3. Trace Up / Trace Down / Trace Both highlights the dependency
%        slice directly in the model.
%     4. "Clear" removes the highlighting and restores the model.
%     5. "Export Ports" writes the slice port info (JSON + CSV) for the
%        downstream requirement-tracing tool.
%
%   Requires: Simulink, Simulink Check (slslicer). See README.md.

core = SlicerCore();

fig = uifigure('Name', 'Model Slicer', ...
    'Position', [100 100 540 430]);

gl = uigridlayout(fig, [6 3]);
gl.RowHeight = {22, 30, 30, 30, 30, '1x'};
gl.ColumnWidth = {'1x', '1x', '1x'};
gl.Padding = [10 10 10 10];
gl.RowSpacing = 8;

lblBlock = uilabel(gl, 'Text', 'Block to trace:');
lblBlock.Layout.Row = 1;
lblBlock.Layout.Column = [1 3];

edtBlock = uieditfield(gl, 'text', ...
    'Tooltip', 'Full block path, e.g. mymodel/Controller/Sum1');
edtBlock.Layout.Row = 2;
edtBlock.Layout.Column = [1 2];

btnPick = uibutton(gl, 'Text', 'Use model selection', ...
    'Tooltip', 'Read the block currently selected in the Simulink editor', ...
    'ButtonPushedFcn', @onPick);
btnPick.Layout.Row = 2;
btnPick.Layout.Column = 3;

btnUp = uibutton(gl, 'Text', 'Trace Up', ...
    'Tooltip', 'Highlight everything the selected block depends on', ...
    'ButtonPushedFcn', @(~, ~) onTrace('upstream'));
btnUp.Layout.Row = 3;
btnUp.Layout.Column = 1;

btnDown = uibutton(gl, 'Text', 'Trace Down', ...
    'Tooltip', 'Highlight everything that depends on the selected block', ...
    'ButtonPushedFcn', @(~, ~) onTrace('downstream'));
btnDown.Layout.Row = 3;
btnDown.Layout.Column = 2;

btnBoth = uibutton(gl, 'Text', 'Trace Both', ...
    'Tooltip', 'Highlight upstream and downstream dependencies', ...
    'ButtonPushedFcn', @(~, ~) onTrace('bidirectional'));
btnBoth.Layout.Row = 3;
btnBoth.Layout.Column = 3;

btnClear = uibutton(gl, 'Text', 'Clear', ...
    'Tooltip', 'Remove highlighting and restore the model', ...
    'ButtonPushedFcn', @onClear);
btnClear.Layout.Row = 4;
btnClear.Layout.Column = 1;

btnExport = uibutton(gl, 'Text', 'Export Ports (JSON + CSV)', ...
    'Tooltip', 'Export slice port info for the requirement-tracing tool', ...
    'ButtonPushedFcn', @onExport);
btnExport.Layout.Row = 4;
btnExport.Layout.Column = [2 3];

lblColor = uilabel(gl, 'Text', 'Highlight color:', ...
    'HorizontalAlignment', 'right');
lblColor.Layout.Row = 5;
lblColor.Layout.Column = 1;

% Maps the human-readable label to the single-letter code slslicer wants.
colorCodes = struct('Red', 'R', 'Green', 'G', 'Blue', 'B');
ddColor = uidropdown(gl, ...
    'Items', {'Red', 'Green', 'Blue'}, ...
    'Value', 'Red', ...
    'Tooltip', 'Slice highlight color; applied to the next trace', ...
    'ValueChangedFcn', @onColor);
ddColor.Layout.Row = 5;
ddColor.Layout.Column = [2 3];
core.HighlightColor = colorCodes.(ddColor.Value);

% Value must be a char vector or a 1-D cell array of char vectors; the
% documented default is {''} - an empty {} is rejected on some releases.
txtLog = uitextarea(gl, 'Editable', 'off', 'Value', {''});
txtLog.Layout.Row = 6;
txtLog.Layout.Column = [1 3];

controls = [btnPick btnUp btnDown btnBoth btnClear btnExport ddColor];

% CloseRequestFcn is attached last so a half-built window can still be
% closed with the default handler if construction above fails.
fig.CloseRequestFcn = @onClose;

logMsg('Ready. Open a model, click a block, then trace.');
if isempty(which('slslicer'))
    logMsg('WARNING: slslicer not found - Model Slicer needs Simulink Check.');
end

%% ------------------------------------------------------------------ %%
%  Callbacks
%% ------------------------------------------------------------------ %%

    function onPick(~, ~)
        guarded(@() refreshBlock(true));
    end

    function onTrace(direction)
        guarded(@() doTrace(direction));
    end

    function onClear(~, ~)
        guarded(@() doClear());
    end

    function onExport(~, ~)
        guarded(@() doExport());
    end

    function onColor(~, ~)
        guarded(@() doColor());
    end

    function onClose(~, ~)
        % Closing must always succeed, otherwise the window becomes
        % impossible to close from the UI.
        try
            if ~isempty(core) && isvalid(core)
                core.clearTrace();
                delete(core);
            end
        catch
        end
        delete(fig);
    end

%% ------------------------------------------------------------------ %%
%  Actions
%% ------------------------------------------------------------------ %%

    function doTrace(direction)
        block = refreshBlock(false);
        if isempty(block)
            error('SlicerGui:noBlock', ...
                ['No block to trace. Click a block in the model, or type ' ...
                 'a full block path into the field.']);
        end
        setBusy(true);
        restorer = onCleanup(@() setBusy(false)); %#ok<NASGU>
        shown = displayName(block);
        core.trace(block, direction);
        logMsg(sprintf('Traced %s from: %s', direction, shown));
    end

    function doClear()
        setBusy(true);
        restorer = onCleanup(@() setBusy(false)); %#ok<NASGU>
        core.clearTrace();
        logMsg('Highlight cleared.');
    end

    function doColor()
        core.HighlightColor = colorCodes.(ddColor.Value);
        % Re-trace so a live slice recolors immediately instead of only on
        % the next trace.
        if ~isempty(core.StartBlock) && ~isempty(core.Direction)
            setBusy(true);
            restorer = onCleanup(@() setBusy(false)); %#ok<NASGU>
            core.trace(core.StartBlock, core.Direction);
            logMsg(['Highlight color: ' ddColor.Value]);
        else
            logMsg(['Highlight color set to ' ddColor.Value ...
                ' (applies on next trace).']);
        end
    end

    function doExport()
        outDir = uigetdir(pwd, 'Select export folder');
        restoreFocus();   % uigetdir sends the uifigure behind before R2025a
        if isequal(outDir, 0)
            logMsg('Export cancelled.');
            return
        end
        setBusy(true);
        restorer = onCleanup(@() setBusy(false)); %#ok<NASGU>
        [~, jsonFile, csvFile] = core.exportPorts(outDir);
        logMsg(['Exported: ' jsonFile]);
        logMsg(['Exported: ' csvFile]);
    end

%% ------------------------------------------------------------------ %%
%  Block selection
%% ------------------------------------------------------------------ %%

    function block = refreshBlock(verbose)
        % Resolve the block to trace: the live Simulink selection wins,
        % otherwise whatever is in the edit field is used.
        block = '';
        sel = selectedBlock();
        if ~isempty(sel)
            block = sel;
        else
            typed = strtrim(edtBlock.Value);
            if ~isempty(typed)
                if getSimulinkBlockHandle(typed) == -1
                    error('SlicerGui:invalidBlock', ...
                        'Block not found: %s', typed);
                end
                block = typed;
            end
        end

        if isempty(block)
            if verbose
                logMsg('No block selected. Click a block in the model first.');
            end
            return
        end

        changed = ~strcmp(edtBlock.Value, block);
        if changed
            edtBlock.Value = block;
        end
        if changed || verbose
            logMsg(['Selected: ' displayName(block)]);
        end
        edtBlock.Tooltip = block;
    end

    function block = selectedBlock()
        % gcb alone is unreliable here: per the doc, the "current block"
        % falls back to the last block loaded when nothing was ever
        % clicked, so it silently returns a block the user never picked.
        % Ask the editor for the actual selection first.
        block = '';
        sys = '';
        try
            sys = gcs;
        catch
            return
        end
        if isempty(sys) || ~bdIsLoaded(bdroot(sys))
            return
        end

        try
            hits = find_system(sys, 'SearchDepth', 1, ...
                'Type', 'block', 'Selected', 'on');
        catch
            hits = {};
        end
        % find_system also reports the searched system itself as selected
        % when it is a subsystem; drop it.
        hits = hits(~strcmp(hits, sys));

        if isscalar(hits)
            block = hits{1};
            return
        end

        % Nothing (or an ambiguous multi-selection) - fall back to gcb,
        % which tracks the most recently clicked block.
        try
            candidate = gcb;
        catch
            candidate = '';
        end
        if ~isempty(candidate) && getSimulinkBlockHandle(candidate) ~= -1
            block = candidate;
        end
    end

%% ------------------------------------------------------------------ %%
%  Helpers
%% ------------------------------------------------------------------ %%

    function guarded(fcn)
        % Every callback goes through here so an error surfaces in the log
        % and in an alert instead of only in the command window.
        try
            fcn();
        catch err
            logMsg(['ERROR: ' err.message]);
            try
                uialert(fig, err.message, 'Model Slicer');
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
        set(controls, 'Enable', state);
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

    function logMsg(msg)
        entry = sprintf('[%s] %s', ...
            char(datetime('now', 'Format', 'HH:mm:ss')), oneLine(msg));
        old = txtLog.Value;
        if ~iscell(old)
            old = cellstr(old);    % a char value would be split per row
        end
        lines = [{entry}; old(:)];
        if numel(lines) > 200
            lines = lines(1:200);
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

    function s = displayName(block)
        % Log-friendly identifier for a block. For In/Out Bus Element
        % blocks the auto-generated block name (InBusElement1, ...) is
        % useless, so show the AUTOSAR-facing PortName.Element and keep
        % the real path in parentheses since trace/export work on it.
        fname = busElementName(block);
        if isempty(fname)
            s = oneLine(block);
        else
            s = [oneLine(fname) '  (' oneLine(block) ')'];
        end
    end

    function name = busElementName(block)
        % '' unless BLOCK is an In/Out Bus Element port, in which case the
        % result is "PortName.Element" (or just PortName for a whole-bus
        % port). Only In/Out Bus Element blocks expose PortName, so a
        % failed/empty read means an ordinary block.
        name = '';
        try
            portName = get_param(block, 'PortName');
        catch
            return
        end
        if isempty(portName)
            return
        end
        element = '';
        try
            element = get_param(block, 'Element');
        catch
        end
        if isempty(element)
            name = char(portName);
        else
            name = [char(portName) '.' char(element)];
        end
    end
end
