"""ARXML Reader GUI (tkinter) - browser + visualization for ArxmlReader.

Run:
    python arxml_gui.py

Features:
    - Load File(s) / Load Folder: parse one or more .arxml files
      (cross-file references merged via AUTOSAR paths).
    - Left: lazy-loading tree of the FULL XML structure; click a node
      to see its details (AR path, attributes, text).
    - Tables tab: typed views (components, ports, interfaces, connectors,
      prototypes, datatypes, elements).
    - Graph tab: connection diagram of a selected composition
      (needs networkx + matplotlib; other tabs work without them).
    - Export Tables: write all typed tables as CSV.

Core parsing needs stdlib only (see arxml_reader.py).
"""

from __future__ import annotations

import tkinter as tk
from datetime import datetime
from tkinter import filedialog, ttk

from arxml_reader import TABLE_COLUMNS, ArxmlReader, Node

try:
    import networkx as nx
    from matplotlib.backends.backend_tkagg import FigureCanvasTkAgg
    from matplotlib.figure import Figure
    HAS_GRAPH = True
except ImportError:  # graph tab degrades gracefully
    HAS_GRAPH = False

MAX_TABLE_ROWS = 5000  # display cap; CSV export always writes everything


class App(tk.Tk):
    def __init__(self) -> None:
        super().__init__()
        self.title("ARXML Reader (Python)")
        self.geometry("1150x680")
        self.reader = ArxmlReader()
        self._tree_nodes: dict[str, Node] = {}  # treeview iid -> Node
        self._build_ui()
        self._log("Ready. Load ARXML file(s) or a folder.")
        if not HAS_GRAPH:
            self._log("Graph tab disabled: pip install networkx matplotlib")

    # -- UI construction ---------------------------------------------------

    def _build_ui(self) -> None:
        toolbar = ttk.Frame(self, padding=4)
        toolbar.pack(fill="x")
        ttk.Button(toolbar, text="Load File(s)",
                   command=self._on_load_files).pack(side="left", padx=2)
        ttk.Button(toolbar, text="Load Folder",
                   command=self._on_load_folder).pack(side="left", padx=2)
        ttk.Button(toolbar, text="Export Tables",
                   command=self._on_export).pack(side="left", padx=2)
        self.status = ttk.Label(toolbar, text="No files loaded.")
        self.status.pack(side="left", padx=12)

        panes = ttk.PanedWindow(self, orient="horizontal")
        panes.pack(fill="both", expand=True)

        # left: XML tree (lazy)
        left = ttk.Frame(panes)
        panes.add(left, weight=1)
        self.xml_tree = ttk.Treeview(left, show="tree")
        ysb = ttk.Scrollbar(left, orient="vertical",
                            command=self.xml_tree.yview)
        self.xml_tree.configure(yscrollcommand=ysb.set)
        self.xml_tree.pack(side="left", fill="both", expand=True)
        ysb.pack(side="right", fill="y")
        self.xml_tree.bind("<<TreeviewOpen>>", self._on_expand)
        self.xml_tree.bind("<<TreeviewSelect>>", self._on_select)

        # right: tabs
        right = ttk.Frame(panes)
        panes.add(right, weight=2)
        self.tabs = ttk.Notebook(right)
        self.tabs.pack(fill="both", expand=True)

        # Details tab
        tab_details = ttk.Frame(self.tabs)
        self.tabs.add(tab_details, text="Details")
        self.detail_text = tk.Text(tab_details, wrap="word",
                                   state="disabled")
        self.detail_text.pack(fill="both", expand=True)

        # Tables tab
        tab_tables = ttk.Frame(self.tabs)
        self.tabs.add(tab_tables, text="Tables")
        bar = ttk.Frame(tab_tables, padding=4)
        bar.pack(fill="x")
        self.table_pick = ttk.Combobox(bar, state="readonly",
                                       values=list(TABLE_COLUMNS))
        self.table_pick.set("components")
        self.table_pick.pack(side="left")
        self.table_pick.bind("<<ComboboxSelected>>",
                             lambda e: self._refresh_table())
        wrap = ttk.Frame(tab_tables)
        wrap.pack(fill="both", expand=True)
        self.table_view = ttk.Treeview(wrap, show="headings")
        tysb = ttk.Scrollbar(wrap, orient="vertical",
                             command=self.table_view.yview)
        txsb = ttk.Scrollbar(tab_tables, orient="horizontal",
                             command=self.table_view.xview)
        self.table_view.configure(yscrollcommand=tysb.set,
                                  xscrollcommand=txsb.set)
        self.table_view.pack(side="left", fill="both", expand=True)
        tysb.pack(side="right", fill="y")
        txsb.pack(fill="x")

        # Graph tab
        tab_graph = ttk.Frame(self.tabs)
        self.tabs.add(tab_graph, text="Graph")
        gbar = ttk.Frame(tab_graph, padding=4)
        gbar.pack(fill="x")
        self.comp_pick = ttk.Combobox(gbar, state="readonly",
                                      values=["(load files first)"], width=50)
        self.comp_pick.current(0)
        self.comp_pick.pack(side="left")
        ttk.Button(gbar, text="Draw",
                   command=self._on_draw).pack(side="left", padx=4)
        self.graph_area = ttk.Frame(tab_graph)
        self.graph_area.pack(fill="both", expand=True)
        self._canvas = None

        # bottom: log
        self.log_text = tk.Text(self, height=6, state="disabled")
        self.log_text.pack(fill="x")

    # -- loading -----------------------------------------------------------

    def _on_load_files(self) -> None:
        files = filedialog.askopenfilenames(
            title="Select ARXML file(s)",
            filetypes=[("ARXML files", "*.arxml *.xml"), ("All files", "*")])
        if files:
            self._do_load(list(files))

    def _on_load_folder(self) -> None:
        d = filedialog.askdirectory(title="Select folder with .arxml files")
        if d:
            self._do_load(d)

    def _do_load(self, source) -> None:
        self._log("Parsing... (large files can take a while)")
        self.update_idletasks()
        try:
            self.reader.load(source)
        except Exception as err:  # surface parse errors to the user
            self._log(f"ERROR: {err}")
            return
        self._rebuild_tree()
        self._refresh_table()
        comps = self.reader.composition_names()
        self.comp_pick["values"] = comps or ["(no compositions found)"]
        self.comp_pick.current(0)
        self.status.config(text=self.reader.summary())
        self._log(f"Loaded: {self.reader.summary()}")

    # -- XML tree (lazy) ----------------------------------------------------

    def _rebuild_tree(self) -> None:
        self.xml_tree.delete(*self.xml_tree.get_children())
        self._tree_nodes.clear()
        for path, tree in zip(self.reader.files, self.reader.trees):
            iid = self.xml_tree.insert("", "end",
                                       text=path.rsplit("\\", 1)[-1])
            self._tree_nodes[iid] = tree
            if tree.children:
                self.xml_tree.insert(iid, "end", text="...",
                                     values=("dummy",))

    def _on_expand(self, _event) -> None:
        iid = self.xml_tree.focus()
        kids = self.xml_tree.get_children(iid)
        if len(kids) == 1 and self.xml_tree.item(kids[0], "values") == ("dummy",):
            self.xml_tree.delete(kids[0])
            node = self._tree_nodes[iid]
            for child in node.children:
                cid = self.xml_tree.insert(iid, "end",
                                           text=self._label(child))
                self._tree_nodes[cid] = child
                if child.children:
                    self.xml_tree.insert(cid, "end", text="...",
                                         values=("dummy",))

    @staticmethod
    def _label(node: Node) -> str:
        if node.name:
            return f"{node.tag} : {node.name}"
        if not node.children and node.text:
            t = node.text if len(node.text) <= 60 else node.text[:57] + "..."
            return f"{node.tag} = {t}"
        return node.tag

    def _on_select(self, _event) -> None:
        sel = self.xml_tree.selection()
        if not sel or sel[0] not in self._tree_nodes:
            return
        node = self._tree_nodes[sel[0]]
        lines = [f"Tag: {node.tag}"]
        if node.name:
            lines.append(f"Name: {node.name}")
        if node.ar_path:
            lines.append(f"AR path: {node.ar_path}")
        if node.attrs:
            attrs = "  ".join(f'{k}="{v}"' for k, v in node.attrs.items())
            lines.append(f"Attributes: {attrs}")
        if node.text:
            lines.append(f"Text: {node.text}")
        lines.append(f"Children: {len(node.children)}")
        for c in node.children[:50]:
            lines.append(f"  - {self._label(c)}")
        if len(node.children) > 50:
            lines.append(f"  ... and {len(node.children) - 50} more")
        self.detail_text.config(state="normal")
        self.detail_text.delete("1.0", "end")
        self.detail_text.insert("1.0", "\n".join(lines))
        self.detail_text.config(state="disabled")

    # -- tables --------------------------------------------------------------

    def _refresh_table(self) -> None:
        name = self.table_pick.get()
        cols = TABLE_COLUMNS[name]
        rows = self.reader.table(name)
        tv = self.table_view
        tv.delete(*tv.get_children())
        tv["columns"] = cols
        for c in cols:
            tv.heading(c, text=c)
            tv.column(c, width=160, stretch=True)
        for row in rows[:MAX_TABLE_ROWS]:
            tv.insert("", "end", values=[row[c] for c in cols])
        if len(rows) > MAX_TABLE_ROWS:
            self._log(f"{name}: showing {MAX_TABLE_ROWS}/{len(rows)} rows "
                      f"(CSV export writes all).")

    # -- graph -----------------------------------------------------------------

    def _on_draw(self) -> None:
        if not HAS_GRAPH:
            self._log("Graph tab needs: pip install networkx matplotlib")
            return
        comp = self.comp_pick.get()
        if not self.reader.files or comp.startswith("("):
            self._log("Load ARXML files with a composition first.")
            return
        nodes, edges = self.reader.connection_graph(comp)
        if not nodes:
            self._log(f"No prototypes/connectors found in {comp}")
            return

        g = nx.DiGraph()
        g.add_nodes_from(nodes)
        labels: dict[tuple, str] = {}
        for frm, to, label in edges:
            g.add_edge(frm, to)
            key = (frm, to)
            labels[key] = (labels[key] + "\n" + label) if key in labels else label

        fig = Figure(figsize=(7, 5), dpi=100)
        axm = fig.add_subplot(111)
        pos = nx.spring_layout(g, seed=3)
        nx.draw_networkx_nodes(g, pos, ax=axm, node_size=1400,
                               node_color="#cfe2ff")
        nx.draw_networkx_labels(g, pos, ax=axm, font_size=8)
        nx.draw_networkx_edges(g, pos, ax=axm, arrows=True,
                               arrowsize=14, connectionstyle="arc3,rad=0.08")
        nx.draw_networkx_edge_labels(g, pos, edge_labels=labels, ax=axm,
                                     font_size=7)
        axm.set_title(comp)
        axm.axis("off")

        if self._canvas is not None:
            self._canvas.get_tk_widget().destroy()
        self._canvas = FigureCanvasTkAgg(fig, master=self.graph_area)
        self._canvas.draw()
        self._canvas.get_tk_widget().pack(fill="both", expand=True)
        self._log(f"Graph: {comp} ({g.number_of_nodes()} nodes, "
                  f"{g.number_of_edges()} edges).")

    # -- export ------------------------------------------------------------------

    def _on_export(self) -> None:
        if not self.reader.files:
            self._log("Nothing to export. Load ARXML files first.")
            return
        d = filedialog.askdirectory(title="Select export folder")
        if not d:
            self._log("Export cancelled.")
            return
        try:
            for f in self.reader.export_tables(d):
                self._log(f"Exported: {f}")
        except Exception as err:
            self._log(f"ERROR: {err}")

    # -- misc ---------------------------------------------------------------------

    def _log(self, msg: str) -> None:
        stamp = datetime.now().strftime("%H:%M:%S")
        self.log_text.config(state="normal")
        self.log_text.insert("end", f"[{stamp}] {msg}\n")
        self.log_text.see("end")
        self.log_text.config(state="disabled")


if __name__ == "__main__":
    App().mainloop()
