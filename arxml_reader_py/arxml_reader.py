r"""ARXML reader core (AUTOSAR Classic 4.x) - headless, stdlib only.

Loads one or more .arxml files, keeps the FULL generic XML tree (every
element, attribute and text stays browsable) and extracts typed tables for
the entities that matter for requirement tracing: software components,
ports, interfaces, connectors, component prototypes and data types.

Cross-file references are resolved through AUTOSAR paths: every element
with a SHORT-NAME is indexed by its AR path (/Pkg/Sub/Elem) in one global
map across all loaded files.

Headless usage:
    from arxml_reader import ArxmlReader
    r = ArxmlReader()
    r.load(r"C:\proj\arxml")               # folder (recursive) or file(s)
    r.ports, r.connectors                  # typed tables (list[dict])
    node = r.find_by_ar_path("/Pkg/Swc")   # generic tree node
    nodes, edges = r.connection_graph("TopComposition")
    r.export_tables("out_dir")             # CSV per table

CLI usage (for CI pipelines):
    python arxml_reader.py <file-or-folder> [...] --export out_dir

Only the standard library is required. If lxml is installed it is used
automatically for faster parsing.
"""

from __future__ import annotations

import argparse
import csv
import sys
from dataclasses import dataclass, field
from pathlib import Path

try:  # lxml is a drop-in speedup; stdlib ElementTree is the fallback
    from lxml import etree as ET  # type: ignore
    _USING_LXML = True
except ImportError:  # pragma: no cover
    import xml.etree.ElementTree as ET  # type: ignore
    _USING_LXML = False

COMPONENT_TAGS = {
    "APPLICATION-SW-COMPONENT-TYPE",
    "COMPOSITION-SW-COMPONENT-TYPE",
    "SERVICE-SW-COMPONENT-TYPE",
    "SENSOR-ACTUATOR-SW-COMPONENT-TYPE",
    "COMPLEX-DEVICE-DRIVER-SW-COMPONENT-TYPE",
    "ECU-ABSTRACTION-SW-COMPONENT-TYPE",
    "PARAMETER-SW-COMPONENT-TYPE",
    "NV-BLOCK-SW-COMPONENT-TYPE",
}
INTERFACE_TAGS = {
    "SENDER-RECEIVER-INTERFACE",
    "CLIENT-SERVER-INTERFACE",
    "MODE-SWITCH-INTERFACE",
    "NV-DATA-INTERFACE",
    "PARAMETER-INTERFACE",
    "TRIGGER-INTERFACE",
}
DATATYPE_TAGS = {
    "IMPLEMENTATION-DATA-TYPE",
    "APPLICATION-PRIMITIVE-DATA-TYPE",
    "APPLICATION-RECORD-DATA-TYPE",
    "APPLICATION-ARRAY-DATA-TYPE",
    "SW-BASE-TYPE",
}

TABLE_COLUMNS = {
    "components": ["Name", "Kind", "ArPath", "File"],
    "ports": ["Component", "Port", "Kind", "Interface", "ArPath", "File"],
    "interfaces": ["Name", "Kind", "Elements", "ArPath", "File"],
    "connectors": ["Composition", "Name", "Kind", "FromComp", "FromPort",
                   "ToComp", "ToPort", "File"],
    "prototypes": ["Composition", "Prototype", "TypeRef", "File"],
    "datatypes": ["Name", "Kind", "ArPath", "File"],
    "elements": ["ArPath", "Tag", "Name", "File"],
}


@dataclass
class Node:
    """One element of the generic XML tree (full-fidelity view)."""
    tag: str
    attrs: dict = field(default_factory=dict)
    text: str = ""
    name: str = ""      # SHORT-NAME child text, if any
    ar_path: str = ""   # AUTOSAR path, only for SHORT-NAMEd elements
    children: list = field(default_factory=list)

    def child(self, tag: str) -> "Node | None":
        for c in self.children:
            if c.tag == tag:
                return c
        return None

    def child_text(self, tag: str) -> str:
        c = self.child(tag)
        return c.text if c else ""

    def text_of_suffix(self, suffix: str) -> str:
        for c in self.children:
            if c.tag.endswith(suffix):
                return c.text
        return ""

    def text_of_prefix(self, prefix: str) -> str:
        for c in self.children:
            if c.tag.startswith(prefix):
                return c.text
        return ""


def _last_seg(ar_path: str) -> str:
    return ar_path.rsplit("/", 1)[-1] if ar_path else ""


class ArxmlReader:
    """Parse ARXML file(s); expose generic tree + typed tables."""

    def __init__(self) -> None:
        self.files: list[str] = []
        self.trees: list[Node] = []          # one generic tree per file
        self.path_map: dict[str, Node] = {}  # AR path -> Node (global)
        self.components: list[dict] = []
        self.ports: list[dict] = []
        self.interfaces: list[dict] = []
        self.connectors: list[dict] = []
        self.prototypes: list[dict] = []
        self.datatypes: list[dict] = []
        self.elements: list[dict] = []

    # -- loading ---------------------------------------------------------

    def load(self, source) -> None:
        """SOURCE: file path, folder (searched recursively), or list of paths."""
        files = self._resolve_source(source)
        if not files:
            raise FileNotFoundError("No .arxml files found in source.")
        self.__init__()  # reset all state
        self.files = files
        for f in files:
            root = ET.parse(f).getroot()
            tree = self._element_to_node(root)
            self._assign_paths(tree, "")
            self.trees.append(tree)
        self._build_index()
        self._extract_typed()

    @staticmethod
    def _resolve_source(source) -> list[str]:
        if isinstance(source, (str, Path)):
            p = Path(source)
            if p.is_dir():
                return sorted(str(f) for f in p.rglob("*.arxml"))
            if p.is_file():
                return [str(p)]
            raise FileNotFoundError(f"Source not found: {source}")
        files = [str(Path(s)) for s in source]
        missing = [f for f in files if not Path(f).is_file()]
        if missing:
            raise FileNotFoundError("File not found: " + ", ".join(missing))
        return files

    @classmethod
    def _element_to_node(cls, el) -> Node:
        node = Node(
            tag=el.tag.split("}")[-1],  # strip xml namespace
            attrs={k.split("}")[-1]: v for k, v in el.attrib.items()},
            text=(el.text or "").strip(),
        )
        for child in el:
            if not isinstance(child.tag, str):
                continue  # lxml comments / processing instructions
            node.children.append(cls._element_to_node(child))
        for c in node.children:
            if c.tag == "SHORT-NAME":
                node.name = c.text
                break
        return node

    @classmethod
    def _assign_paths(cls, node: Node, parent_path: str) -> None:
        # AUTOSAR path semantics: only SHORT-NAMEd elements get a path;
        # pure containers (PORTS, DATA-ELEMENTS...) pass it through.
        base = parent_path
        if node.name:
            node.ar_path = f"{parent_path}/{node.name}"
            base = node.ar_path
        for c in node.children:
            cls._assign_paths(c, base)

    def _build_index(self) -> None:
        for tree, file in zip(self.trees, self.files):
            stack = [tree]
            while stack:
                node = stack.pop()
                if node.ar_path:
                    self.elements.append({
                        "ArPath": node.ar_path, "Tag": node.tag,
                        "Name": node.name, "File": file,
                    })
                    self.path_map.setdefault(node.ar_path, node)
                stack.extend(reversed(node.children))

    # -- typed extraction --------------------------------------------------

    def _extract_typed(self) -> None:
        for tree, file in zip(self.trees, self.files):
            stack = [tree]
            while stack:
                node = stack.pop()
                if node.tag in COMPONENT_TAGS:
                    self.components.append({
                        "Name": node.name, "Kind": node.tag,
                        "ArPath": node.ar_path, "File": file,
                    })
                    self._parse_ports(node, file)
                    if node.tag == "COMPOSITION-SW-COMPONENT-TYPE":
                        self._parse_composition(node, file)
                elif node.tag in INTERFACE_TAGS:
                    self.interfaces.append({
                        "Name": node.name, "Kind": node.tag,
                        "Elements": self._element_list(node),
                        "ArPath": node.ar_path, "File": file,
                    })
                elif node.tag in DATATYPE_TAGS:
                    self.datatypes.append({
                        "Name": node.name, "Kind": node.tag,
                        "ArPath": node.ar_path, "File": file,
                    })
                stack.extend(reversed(node.children))

    def _parse_ports(self, comp: Node, file: str) -> None:
        ports = comp.child("PORTS")
        if not ports:
            return
        kind_by_tag = {"P-PORT-PROTOTYPE": "P", "R-PORT-PROTOTYPE": "R",
                       "PR-PORT-PROTOTYPE": "PR"}
        for p in ports.children:
            kind = kind_by_tag.get(p.tag)
            if not kind:
                continue
            self.ports.append({
                "Component": comp.name, "Port": p.name, "Kind": kind,
                "Interface": p.text_of_suffix("-INTERFACE-TREF"),
                "ArPath": p.ar_path, "File": file,
            })

    def _parse_composition(self, comp: Node, file: str) -> None:
        comps = comp.child("COMPONENTS")
        if comps:
            for pr in comps.children:
                if pr.tag == "SW-COMPONENT-PROTOTYPE":
                    self.prototypes.append({
                        "Composition": comp.name, "Prototype": pr.name,
                        "TypeRef": pr.child_text("TYPE-TREF"), "File": file,
                    })
        conns = comp.child("CONNECTORS")
        if not conns:
            return
        for c in conns.children:
            if c.tag == "ASSEMBLY-SW-CONNECTOR":
                p = c.child("PROVIDER-IREF")
                r = c.child("REQUESTER-IREF")
                if not (p and r):
                    continue
                self.connectors.append({
                    "Composition": comp.name, "Name": c.name,
                    "Kind": "Assembly",
                    "FromComp": _last_seg(p.child_text("CONTEXT-COMPONENT-REF")),
                    "FromPort": _last_seg(p.text_of_prefix("TARGET-")),
                    "ToComp": _last_seg(r.child_text("CONTEXT-COMPONENT-REF")),
                    "ToPort": _last_seg(r.text_of_prefix("TARGET-")),
                    "File": file,
                })
            elif c.tag == "DELEGATION-SW-CONNECTOR":
                inner = c.child("INNER-PORT-IREF")
                outer_port = _last_seg(c.child_text("OUTER-PORT-REF"))
                if not inner or not inner.children:
                    continue
                iref = inner.children[0]
                ctx = _last_seg(iref.child_text("CONTEXT-COMPONENT-REF"))
                tgt = _last_seg(iref.text_of_prefix("TARGET-"))
                if iref.tag.startswith("R-PORT"):
                    # data flows from the composition boundary inward
                    frm, to = (comp.name, outer_port), (ctx, tgt)
                else:
                    frm, to = (ctx, tgt), (comp.name, outer_port)
                self.connectors.append({
                    "Composition": comp.name, "Name": c.name,
                    "Kind": "Delegation",
                    "FromComp": frm[0], "FromPort": frm[1],
                    "ToComp": to[0], "ToPort": to[1], "File": file,
                })

    @staticmethod
    def _element_list(iface: Node) -> str:
        """Interface payload names one container level down."""
        names = [g.name for c in iface.children for g in c.children if g.name]
        return ", ".join(names)

    # -- queries -----------------------------------------------------------

    def find_by_ar_path(self, ar_path: str) -> Node | None:
        return self.path_map.get(ar_path)

    def composition_names(self) -> list[str]:
        return [c["Name"] for c in self.components
                if c["Kind"] == "COMPOSITION-SW-COMPONENT-TYPE"]

    def connection_graph(self, composition: str):
        """Return (nodes, edges) for one composition.

        nodes: list[str] - prototypes + the composition itself
        edges: list[(from_comp, to_comp, 'fromPort -> toPort')]
        """
        protos = [p["Prototype"] for p in self.prototypes
                  if p["Composition"] == composition]
        conns = [c for c in self.connectors
                 if c["Composition"] == composition]
        nodes = sorted({*protos, composition,
                        *(c["FromComp"] for c in conns),
                        *(c["ToComp"] for c in conns)} - {""})
        edges = [(c["FromComp"], c["ToComp"],
                  f'{c["FromPort"]} -> {c["ToPort"]}') for c in conns]
        return nodes, edges

    def table(self, name: str) -> list[dict]:
        if name not in TABLE_COLUMNS:
            raise KeyError(f"Unknown table: {name}")
        return getattr(self, name)

    # -- export ------------------------------------------------------------

    def export_tables(self, out_dir) -> list[str]:
        """Write every typed table as CSV; returns the written paths."""
        out = Path(out_dir)
        out.mkdir(parents=True, exist_ok=True)
        written = []
        for name, cols in TABLE_COLUMNS.items():
            path = out / f"arxml_{name}.csv"
            with open(path, "w", newline="", encoding="utf-8") as fh:
                w = csv.DictWriter(fh, fieldnames=cols)
                w.writeheader()
                w.writerows(getattr(self, name))
            written.append(str(path))
        return written

    def summary(self) -> str:
        return (f"{len(self.files)} file(s) | {len(self.elements)} elements | "
                f"{len(self.components)} components | {len(self.ports)} ports | "
                f"{len(self.connectors)} connectors")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(
        description="Parse AUTOSAR Classic 4.x ARXML files; print a summary "
                    "and optionally export typed tables as CSV.")
    ap.add_argument("source", nargs="+",
                    help=".arxml file(s) and/or folder(s) (searched recursively)")
    ap.add_argument("--export", metavar="DIR",
                    help="write typed tables as CSV into DIR")
    args = ap.parse_args(argv)

    files: list[str] = []
    for s in args.source:
        files.extend(ArxmlReader._resolve_source(s))

    r = ArxmlReader()
    r.load(files)
    print(f"parser: {'lxml' if _USING_LXML else 'xml.etree (stdlib)'}")
    print(r.summary())
    if args.export:
        for f in r.export_tables(args.export):
            print(f"exported: {f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
