function fig = slicer_gui()
%SLICER_GUI GUI front-end for SlicerCore (Model Slicer block tracing).
%   fig = slicer_gui() opens the tool window.
%
%   Workflow:
%     1. Open a Simulink model and click the block you want to trace.
%     2. Press "Get selected block" (or just press a Trace button - the
%        current selection is picked up automatically).
%     3. Trace Up / Trace Down / Trace Both highlights the dependency
%        slice directly in the model.
%     4. "Clear" removes the highlighting and restores the model.
%     5. "Export Ports" writes the slice port info (JSON + CSV) for the
%        downstream requirement-tracing tool.
%
%   Requires: Simulink, Simulink Check (slslicer). See README.md.

core = SlicerCore();
selBlock = '';

fig = uifigure('Name', 'Model Slicer', ...
    'Position', [100 100 460 380], ...
    'CloseRequestFcn', @onClose);

gl = uigridlayout(fig, [5 3]);
gl.RowHeight = {24, 32, 38, 32, '1x'};
gl.ColumnWidth = {'1x', '1x', '1x'};
gl.Padding = [10 10 10 10];

lblBlock = uilabel(gl, 'Text', 'Selected block: (none)');
lblBlock.Layout.Row = 1;
lblBlock.Layout.Column = [1 3];

btnPick = uibutton(gl, 'Text', 'Get selected block (gcb)', ...
    'ButtonPushedFcn', @onPick);
btnPick.Layout.Row = 2;
btnPick.Layout.Column = [1 3];

btnUp = uibutton(gl, 'Text', 'Trace Up', ...
    'Tooltip', 'Highlight everything the selected block depends on', ...
    'ButtonPushedFcn', @(~, ~) doTrace('upstream'));
btnUp.Layout.Row = 3;
btnUp.Layout.Column = 1;

btnDown = uibutton(gl, 'Text', 'Trace Down', ...
    'Tooltip', 'Highlight everything that depends on the selected block', ...
    'ButtonPushedFcn', @(~, ~) doTrace('downstream'));
btnDown.Layout.Row = 3;
btnDown.Layout.Column = 2;

btnBoth = uibutton(gl, 'Text', 'Trace Both', ...
    'Tooltip', 'Highlight upstream and downstream dependencies', ...
    'ButtonPushedFcn', @(~, ~) doTrace('bidirectional'));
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

txtLog = uitextarea(gl, 'Editable', 'off', 'Value', {});
txtLog.Layout.Row = 5;
txtLog.Layout.Column = [1 3];

logMsg('Ready. Open a model, click a block, then trace.');

    function onPick(varargin)
        b = gcb;
        if isempty(b)
            logMsg('No block selected. Click a block in the model first.');
            return
        end
        selBlock = b;
        lblBlock.Text = ['Selected block: ' b];
        logMsg(['Selected: ' b]);
    end

    function doTrace(direction)
        % Always refresh from the current selection so the user can skip
        % the explicit pick step.
        prev = selBlock;
        onPick();
        if isempty(selBlock)
            return
        end
        if isempty(prev) || ~strcmp(prev, selBlock)
            % selection changed; label/log already updated by onPick
        end
        try
            core.trace(selBlock, direction);
            logMsg(sprintf('Traced %s from: %s', direction, selBlock));
        catch err
            logMsg(['ERROR: ' err.message]);
        end
    end

    function onClear(~, ~)
        try
            core.clearTrace();
            logMsg('Highlight cleared.');
        catch err
            logMsg(['ERROR: ' err.message]);
        end
    end

    function onExport(~, ~)
        outDir = uigetdir(pwd, 'Select export folder');
        if isequal(outDir, 0)
            logMsg('Export cancelled.');
            return
        end
        try
            [~, jsonFile, csvFile] = core.exportPorts(outDir);
            logMsg(['Exported: ' jsonFile]);
            logMsg(['Exported: ' csvFile]);
        catch err
            logMsg(['ERROR: ' err.message]);
        end
    end

    function onClose(~, ~)
        try
            core.clearTrace();
        catch
            % Closing the GUI must always succeed.
        end
        delete(core);
        delete(fig);
    end

    function logMsg(msg)
        stamp = char(datetime('now', 'Format', 'HH:mm:ss'));
        txtLog.Value = [{sprintf('[%s] %s', stamp, msg)}; txtLog.Value(:)];
    end
end
