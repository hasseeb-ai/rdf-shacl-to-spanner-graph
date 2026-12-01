"""Deterministic SKOS Taxonomy Parser, Prompt Summarizer, Seed DML Generator, and DDL Linter.

Implements Approach 4 (Unified SKOS 4-Table Pattern) for Google Cloud Spanner Graph:
  - ConceptSchemes (SchemeCode PK)
  - Concepts (SchemeCode, ConceptCode PK, with Notations ARRAY, ScopeNote, IsTopConcept, IsAssignable, ExtraAttributes JSON)
  - ConceptBroaderEdges (SchemeCode, ConceptCode, BroaderConceptCode PK)
  - ConceptRelatedEdges (FromSchemeCode, FromConceptCode, ToSchemeCode, ToConceptCode, RelationType PK)

Zero LLM calls are required to parse SKOS taxonomies or generate seed DML.
"""

from __future__ import annotations

import dataclasses
import json
import os
import re
from typing import Iterable

import rdflib
from rdflib import Graph, Namespace, OWL, RDF, RDFS

SKOS = Namespace("http://www.w3.org/2004/02/skos/core#")
DCTERMS = Namespace("http://purl.org/dc/terms/")
SH = Namespace("http://www.w3.org/ns/shacl#")

SKOS_STANDARD_PREDICATES = {
    RDF.type,
    SKOS.inScheme,
    SKOS.topConceptOf,
    SKOS.hasTopConcept,
    SKOS.notation,
    SKOS.prefLabel,
    SKOS.altLabel,
    SKOS.definition,
    SKOS.scopeNote,
    SKOS.editorialNote,
    SKOS.broader,
    SKOS.narrower,
    SKOS.related,
    SKOS.broadMatch,
    SKOS.narrowMatch,
    SKOS.closeMatch,
    SKOS.exactMatch,
    SKOS.relatedMatch,
    DCTERMS.creator,
    DCTERMS.source,
    OWL.versionInfo,
    RDFS.label,
    RDFS.comment,
}

CROSS_SCHEME_RELATIONS: list[tuple[rdflib.URIRef, str]] = [
    (SKOS.related, "RELATED"),
    (SKOS.broadMatch, "BROAD_MATCH"),
    (SKOS.narrowMatch, "NARROW_MATCH"),
    (SKOS.closeMatch, "CLOSE_MATCH"),
    (SKOS.exactMatch, "EXACT_MATCH"),
    (SKOS.relatedMatch, "RELATED_MATCH"),
]

UNIFIED_SKOS_TABLES = {
    "ConceptSchemes",
    "Concepts",
    "ConceptBroaderEdges",
    "ConceptRelatedEdges",
}


@dataclasses.dataclass
class SkosSchemeRow:
    scheme_code: str
    scheme_iri: str
    pref_label: str
    definition: str | None = None
    creator: str | None = None
    scope_note: str | None = None
    version_info: str | None = None


@dataclasses.dataclass
class SkosConceptRow:
    scheme_code: str
    concept_code: str
    concept_iri: str
    pref_label: str
    notations: list[str] = dataclasses.field(default_factory=list)
    definition: str | None = None
    scope_note: str | None = None
    is_top_concept: bool = False
    is_assignable: bool = True
    extra_attributes: dict[str, object] | None = None


@dataclasses.dataclass
class SkosBroaderRow:
    scheme_code: str
    concept_code: str
    broader_concept_code: str


@dataclasses.dataclass
class SkosRelatedRow:
    from_scheme_code: str
    from_concept_code: str
    to_scheme_code: str
    to_concept_code: str
    relation_type: str


@dataclasses.dataclass
class SkosTaxonomyBundle:
    schemes: list[SkosSchemeRow]
    concepts: list[SkosConceptRow]
    broader_edges: list[SkosBroaderRow]
    related_edges: list[SkosRelatedRow]
    source_files: list[str] = dataclasses.field(default_factory=list)
    iri_to_code: dict[str, tuple[str, str]] = dataclasses.field(default_factory=dict)
    notation_to_code: dict[tuple[str, str], str] = dataclasses.field(default_factory=dict)
    assignability_constrained_schemes: set[str] = dataclasses.field(default_factory=set)

    @property
    def is_empty(self) -> bool:
        return len(self.schemes) == 0 and len(self.concepts) == 0

    def resolve_concept_code(self, raw_value: str, scheme_code: str | None = None) -> str | None:
        """Resolves a concept IRI, CURIE, or alternate skos:notation to its canonical ConceptCode."""
        val = str(raw_value).strip()
        if not val:
            return None
        if val in self.iri_to_code:
            return self.iri_to_code[val][1]
        if scheme_code and (scheme_code, val) in self.notation_to_code:
            return self.notation_to_code[(scheme_code, val)]
        # Fallback: match local fragment if unique within scheme
        local = extract_concept_code(val)
        if scheme_code and (scheme_code, local) in self.notation_to_code:
            return self.notation_to_code[(scheme_code, local)]
        return None


def _sql_str(val: str | None) -> str:
    if val is None:
        return "NULL"
    escaped = val.replace("\\", "\\\\").replace("'", "\\'").replace("\n", "\\n").replace("\r", "")
    return f"'{escaped}'"


def _sql_bool(val: bool) -> str:
    return "TRUE" if val else "FALSE"


def _sql_str_array(vals: list[str]) -> str:
    if not vals:
        return "ARRAY<STRING>[]"
    return "[" + ", ".join(_sql_str(v) for v in vals) + "]"


def _sql_json(obj: dict[str, object] | None) -> str:
    if not obj:
        return "NULL"
    raw = json.dumps(obj, sort_keys=True, ensure_ascii=False)
    escaped = raw.replace("\\", "\\\\").replace("'", "\\'")
    return f"JSON '{escaped}'"


def extract_scheme_code(scheme_iri: str) -> str:
    """Extracts a concise, deterministic SchemeCode from a SKOS ConceptScheme IRI.

    Examples:
      https://kg.skybridge-aviation.example/taxonomy/observation-polarity/scheme -> observation-polarity
      https://example.org/vocab/StatusScheme                           -> StatusScheme
    """
    s = str(scheme_iri).strip()
    if "#" in s:
        frag = s.rsplit("#", 1)[-1]
        if frag.lower() not in ("scheme", "conceptscheme"):
            return frag
        s = s.rsplit("#", 1)[0]
    parts = [p for p in s.rstrip("/").split("/") if p]
    if len(parts) >= 2 and parts[-1].lower() in ("scheme", "conceptscheme"):
        return parts[-2]
    return parts[-1] if parts else s


def extract_concept_code(concept_iri: str) -> str:
    """Extracts the canonical ConceptCode local fragment from a SKOS Concept IRI."""
    s = str(concept_iri).strip()
    if "#" in s:
        return s.rsplit("#", 1)[-1]
    return s.rstrip("/").rsplit("/", 1)[-1]


def _local_name(uri: str) -> str:
    s = str(uri).strip()
    if "#" in s:
        return s.rsplit("#", 1)[-1]
    return s.rstrip("/").rsplit("/", 1)[-1]


def _pick_preferred_literal(graph: Graph, subj: rdflib.term.Node, pred: rdflib.URIRef) -> str | None:
    """Picks an English literal if available, otherwise the first deterministic literal."""
    lits = list(graph.objects(subj, pred))
    if not lits:
        return None
    en_lits = sorted(str(l) for l in lits if getattr(l, "language", None) == "en")
    if en_lits:
        return en_lits[0]
    return sorted(str(l) for l in lits)[0]


def _detect_shacl_assignability_rules(shacl_content: str | None) -> dict[str, set[str]]:
    """Inspects SHACL shapes to detect schemes where top-level group concepts are non-assignable.

    Returns:
        dict mapping scheme_code -> set of exception concept codes that remain assignable even if top-level.
    """
    if not shacl_content:
        return {}

    rules: dict[str, set[str]] = {}
    sh_g = Graph()
    try:
        sh_g.parse(data=shacl_content, format="turtle")
    except Exception:
        return rules

    # 1. Identify helper NodeShapes mapping shape -> scheme_code (via sh:path skos:inScheme ; sh:hasValue <scheme>)
    shape_to_scheme: dict[rdflib.term.Node, str] = {}
    for shape in sh_g.subjects(SH.property, None):
        for pshape in sh_g.objects(shape, SH.property):
            if (pshape, SH.path, SKOS.inScheme) in sh_g:
                scheme_val = sh_g.value(pshape, SH.hasValue)
                if scheme_val:
                    shape_to_scheme[shape] = extract_scheme_code(str(scheme_val))

    # 2. Identify "non-group" helper NodeShapes (requiring sh:path skos:broader ; sh:minCount >= 1)
    non_group_shapes: set[rdflib.term.Node] = set()
    for shape in sh_g.subjects(SH.property, None):
        for pshape in sh_g.objects(shape, SH.property):
            if (pshape, SH.path, SKOS.broader) in sh_g:
                min_c = sh_g.value(pshape, SH.minCount)
                try:
                    if min_c is not None and int(str(min_c)) >= 1:
                        non_group_shapes.add(shape)
                except ValueError:
                    pass

    # Link any property shape that applies BOTH an In*Scheme shape and a non-group shape
    for pshape in sh_g.subjects(SH.node, None):
        node_shapes = list(sh_g.objects(pshape, SH.node))
        matched_schemes = [shape_to_scheme[ns] for ns in node_shapes if ns in shape_to_scheme]
        if matched_schemes and any(ns in non_group_shapes for ns in node_shapes):
            for sc in matched_schemes:
                rules.setdefault(sc, set())

    # 3. Inspect sh:SPARQLConstraint queries rejecting topConceptOf <scheme> with optional FILTER (?v != <exception>)
    turtle_ns = {pfx: str(ns) for pfx, ns in sh_g.namespace_manager.namespaces()}
    for sparql_node in sh_g.subjects(SH.select, None):
        query_text = str(sh_g.value(sparql_node, SH.select) or "")
        sparql_prefixes = dict(turtle_ns)
        for pm in re.finditer(r"PREFIX\s+([A-Za-z_][\w-]*)\s*:\s*<([^>]+)>", query_text, re.IGNORECASE):
            sparql_prefixes[pm.group(1)] = pm.group(2)

        def _resolve_term(raw_iri: str | None, raw_qname: str | None) -> str | None:
            if raw_iri:
                return raw_iri
            if raw_qname and ":" in raw_qname:
                pfx, local = raw_qname.split(":", 1)
                if pfx in sparql_prefixes:
                    return sparql_prefixes[pfx] + local
                return raw_qname
            return None

        top_m = re.search(
            r"(?:topConceptOf>|\bskos:topConceptOf)\s+(?:<([^>]+)>|([A-Za-z_][\w-]*:[A-Za-z0-9_.-]+))",
            query_text,
            re.IGNORECASE,
        )
        if not top_m:
            continue
        scheme_ref = _resolve_term(top_m.group(1), top_m.group(2))
        if not scheme_ref:
            continue
        scheme_code = extract_scheme_code(scheme_ref)
        exceptions: set[str] = rules.setdefault(scheme_code, set())
        for exc_m in re.finditer(
            r"!=\s*(?:<([^>]+)>|([A-Za-z_][\w-]*:[A-Za-z0-9_.-]+))",
            query_text,
        ):
            exc_ref = _resolve_term(exc_m.group(1), exc_m.group(2))
            if exc_ref:
                exceptions.add(extract_concept_code(exc_ref))

    return rules


def _parse_graph_into_bundle(
    g: Graph,
    shacl_content: str | None = None,
    source_files: list[str] | None = None,
) -> SkosTaxonomyBundle:
    """Converts an rdflib Graph containing SKOS definitions into a SkosTaxonomyBundle."""
    non_assignable_rules = _detect_shacl_assignability_rules(shacl_content)

    schemes_rows: list[SkosSchemeRow] = []
    concepts_rows: list[SkosConceptRow] = []
    broader_rows: list[SkosBroaderRow] = []
    related_rows: list[SkosRelatedRow] = []
    iri_to_code: dict[str, tuple[str, str]] = {}
    notation_to_code: dict[tuple[str, str], str] = {}

    scheme_uris = sorted(
        {s for s in g.subjects(RDF.type, SKOS.ConceptScheme) if isinstance(s, rdflib.URIRef)},
        key=lambda u: extract_scheme_code(str(u)),
    )

    # Also discover schemes referenced via skos:inScheme even if rdf:type skos:ConceptScheme was omitted
    in_scheme_uris = {o for o in g.objects(None, SKOS.inScheme) if isinstance(o, rdflib.URIRef)}
    for extra_s in sorted(in_scheme_uris - set(scheme_uris), key=lambda u: extract_scheme_code(str(u))):
        scheme_uris.append(extra_s)

    seen_schemes: set[str] = set()
    for s_uri in scheme_uris:
        s_iri = str(s_uri)
        s_code = extract_scheme_code(s_iri)
        if s_code in seen_schemes:
            continue
        seen_schemes.add(s_code)

        schemes_rows.append(
            SkosSchemeRow(
                scheme_code=s_code,
                scheme_iri=s_iri,
                pref_label=_pick_preferred_literal(g, s_uri, SKOS.prefLabel) or s_code,
                definition=_pick_preferred_literal(g, s_uri, SKOS.definition),
                creator=_pick_preferred_literal(g, s_uri, DCTERMS.creator),
                scope_note=_pick_preferred_literal(g, s_uri, SKOS.scopeNote),
                version_info=_pick_preferred_literal(g, s_uri, OWL.versionInfo),
            )
        )

        # Collect concepts in this scheme (via skos:inScheme or skos:topConceptOf / hasTopConcept)
        concept_uris = {
            c for c in g.subjects(SKOS.inScheme, s_uri) if isinstance(c, rdflib.URIRef)
        } | {
            c for c in g.subjects(SKOS.topConceptOf, s_uri) if isinstance(c, rdflib.URIRef)
        } | {
            c for c in g.objects(s_uri, SKOS.hasTopConcept) if isinstance(c, rdflib.URIRef)
        }

        seen_concepts: set[str] = set()
        for c_uri in sorted(concept_uris, key=lambda u: extract_concept_code(str(u))):
            c_iri = str(c_uri)
            c_code = extract_concept_code(c_iri)
            if c_code in seen_concepts:
                continue
            seen_concepts.add(c_code)
            iri_to_code[c_iri] = (s_code, c_code)
            notation_to_code[(s_code, c_code)] = c_code

            notations = sorted({str(n) for n in g.objects(c_uri, SKOS.notation)})
            for n in notations:
                notation_to_code[(s_code, n)] = c_code

            broaders = sorted(
                {
                    extract_concept_code(str(b))
                    for b in g.objects(c_uri, SKOS.broader)
                    if isinstance(b, rdflib.URIRef) and extract_concept_code(str(b)) != c_code
                }
                | {
                    extract_concept_code(str(b))
                    for b in g.subjects(SKOS.narrower, c_uri)
                    if isinstance(b, rdflib.URIRef) and extract_concept_code(str(b)) != c_code
                }
            )

            is_top = (
                (c_uri, SKOS.topConceptOf, s_uri) in g
                or (s_uri, SKOS.hasTopConcept, c_uri) in g
                or (not broaders)
            )

            is_assignable = True
            if s_code in non_assignable_rules:
                exceptions = non_assignable_rules[s_code]
                if is_top and not broaders and c_code not in exceptions:
                    is_assignable = False

            extra: dict[str, object] = {}
            for pred, obj in g.predicate_objects(c_uri):
                if pred not in SKOS_STANDARD_PREDICATES:
                    k = _local_name(str(pred))
                    if isinstance(obj, rdflib.Literal):
                        py_val = obj.toPython()
                        val: object = py_val if isinstance(py_val, (bool, int, float, str)) else str(obj)
                    else:
                        val = str(obj)
                    if k in extra:
                        if isinstance(extra[k], list):
                            extra[k].append(val)
                        else:
                            extra[k] = [extra[k], val]
                    else:
                        extra[k] = val

            concepts_rows.append(
                SkosConceptRow(
                    scheme_code=s_code,
                    concept_code=c_code,
                    concept_iri=c_iri,
                    pref_label=_pick_preferred_literal(g, c_uri, SKOS.prefLabel) or c_code,
                    notations=notations,
                    definition=_pick_preferred_literal(g, c_uri, SKOS.definition),
                    scope_note=_pick_preferred_literal(g, c_uri, SKOS.scopeNote),
                    is_top_concept=is_top,
                    is_assignable=is_assignable,
                    extra_attributes=extra or None,
                )
            )

            for b_code in broaders:
                broader_rows.append(
                    SkosBroaderRow(
                        scheme_code=s_code,
                        concept_code=c_code,
                        broader_concept_code=b_code,
                    )
                )

    # Filter broader edges so parent exists in same scheme
    valid_concepts = {(c.scheme_code, c.concept_code) for c in concepts_rows}
    broader_rows = [
        b
        for b in broader_rows
        if (b.scheme_code, b.broader_concept_code) in valid_concepts
    ]

    # Cross-scheme & associative SKOS relations
    seen_rel: set[tuple[str, str, str, str, str]] = set()
    for pred, rel_type in CROSS_SCHEME_RELATIONS:
        for subj, obj in sorted(g.subject_objects(pred), key=lambda pair: (str(pair[0]), str(pair[1]))):
            s_key = iri_to_code.get(str(subj))
            o_key = iri_to_code.get(str(obj))
            if s_key and o_key:
                sig = (s_key[0], s_key[1], o_key[0], o_key[1], rel_type)
                if sig not in seen_rel:
                    seen_rel.add(sig)
                    related_rows.append(
                        SkosRelatedRow(
                            from_scheme_code=s_key[0],
                            from_concept_code=s_key[1],
                            to_scheme_code=o_key[0],
                            to_concept_code=o_key[1],
                            relation_type=rel_type,
                        )
                    )

    assignability_schemes = {
        c.scheme_code for c in concepts_rows if not c.is_assignable
    }

    return SkosTaxonomyBundle(
        schemes=schemes_rows,
        concepts=concepts_rows,
        broader_edges=broader_rows,
        related_edges=related_rows,
        source_files=list(source_files or []),
        iri_to_code=iri_to_code,
        notation_to_code=notation_to_code,
        assignability_constrained_schemes=assignability_schemes,
    )


def _guess_rdf_format(file_path: str) -> str | None:
    lower = file_path.lower()
    if lower.endswith((".ttl", ".turtle")):
        return "turtle"
    if lower.endswith((".xml", ".rdf")):
        return "xml"
    if lower.endswith(".nt"):
        return "nt"
    if lower.endswith(".jsonld"):
        return "json-ld"
    return None


def parse_skos_taxonomies(
    taxonomy_paths: str | Iterable[str] | None,
    shacl_content: str | None = None,
) -> SkosTaxonomyBundle:
    """Parses one or more SKOS taxonomy RDF files into a unified SkosTaxonomyBundle."""
    if not taxonomy_paths:
        return SkosTaxonomyBundle([], [], [], [])
    paths = [taxonomy_paths] if isinstance(taxonomy_paths, str) else [p for p in taxonomy_paths if p]
    g = Graph()
    loaded_files: list[str] = []
    for path in paths:
        if not os.path.exists(path):
            raise FileNotFoundError(f"Taxonomy file not found: {path}")
        fmt = _guess_rdf_format(path)
        if fmt:
            g.parse(path, format=fmt)
        else:
            g.parse(path)
        loaded_files.append(path)
    return _parse_graph_into_bundle(g, shacl_content=shacl_content, source_files=loaded_files)


def parse_skos_taxonomies_from_text(
    taxonomy_content: str | None,
    shacl_content: str | None = None,
    rdf_format: str = "turtle",
) -> SkosTaxonomyBundle:
    """Parses raw SKOS taxonomy Turtle/RDF content string into a SkosTaxonomyBundle."""
    if not taxonomy_content or not taxonomy_content.strip():
        return SkosTaxonomyBundle([], [], [], [])
    g = Graph()
    g.parse(data=taxonomy_content, format=rdf_format)
    return _parse_graph_into_bundle(g, shacl_content=shacl_content)


def _scheme_max_depth(scheme_code: str, bundle: SkosTaxonomyBundle) -> int:
    parents: dict[str, list[str]] = {}
    for b in bundle.broader_edges:
        if b.scheme_code == scheme_code:
            parents.setdefault(b.concept_code, []).append(b.broader_concept_code)

    memo: dict[str, int] = {}

    def _depth(code: str, visiting: set[str]) -> int:
        if code in memo:
            return memo[code]
        if code in visiting:
            return 1
        visiting.add(code)
        d = 1 + max((_depth(p, visiting) for p in parents.get(code, [])), default=0)
        visiting.remove(code)
        memo[code] = d
        return d

    codes = [c.concept_code for c in bundle.concepts if c.scheme_code == scheme_code]
    return max((_depth(c, set()) for c in codes), default=0)


def summarize_skos_taxonomy(bundle: SkosTaxonomyBundle) -> str:
    """Produces a compact, high-signal SKOS taxonomy summary for LLM translation/validation/query prompts."""
    if bundle.is_empty:
        return ""

    by_scheme: dict[str, list[SkosConceptRow]] = {}
    for c in bundle.concepts:
        by_scheme.setdefault(c.scheme_code, []).append(c)

    broader_counts: dict[str, int] = {}
    for b in bundle.broader_edges:
        broader_counts[b.scheme_code] = broader_counts.get(b.scheme_code, 0) + 1

    lines: list[str] = [
        f"SKOS Taxonomy Summary ({len(bundle.schemes)} ConceptSchemes, {len(bundle.concepts)} Concepts, "
        f"{len(bundle.broader_edges)} skos:broader hierarchy edges, {len(bundle.related_edges)} cross-scheme links):",
        "",
        "| SchemeCode | SchemeIri | PrefLabel | Concepts | Depth | AssignableOnly | Sample Assignable Codes | Extra / Governance Signals |",
        "|---|---|---|---:|---:|---|---|---|",
    ]

    for s in bundle.schemes:
        c_list = by_scheme.get(s.scheme_code, [])
        depth = _scheme_max_depth(s.scheme_code, bundle)
        assignable = [c for c in c_list if c.is_assignable]
        non_assign = [c for c in c_list if not c.is_assignable]
        sample_codes = ", ".join(f"`{c.concept_code}` ({c.pref_label})" for c in assignable[:4])
        if len(assignable) > 4:
            sample_codes += f", ... (+{len(assignable) - 4})"

        signals: list[str] = []
        if non_assign:
            signals.append(
                f"{len(non_assign)} non-assignable parent groups (e.g. {', '.join(c.concept_code for c in non_assign[:3])})"
            )
        if any(len(c.notations) > 1 for c in c_list):
            signals.append("multi-notation codes")
        scope_notes = sorted({c.scope_note for c in c_list if c.scope_note})
        if scope_notes:
            signals.append(f"scopeNote values: {', '.join(scope_notes[:3])}")
        extra_keys = sorted(
            {k for c in c_list if c.extra_attributes for k in c.extra_attributes.keys()}
        )
        if extra_keys:
            signals.append(f"ExtraAttributes JSON keys: {', '.join(extra_keys)}")

        assign_flag = "YES (`IsAssignable=TRUE`)" if s.scheme_code in bundle.assignability_constrained_schemes else "No (all assignable)"
        default_sig = f"{depth}-level hierarchy" if depth > 1 else "flat controlled vocabulary"
        lines.append(
            f"| `{s.scheme_code}` | `{s.scheme_iri}` | {s.pref_label} | {len(c_list)} | {depth} | "
            f"{assign_flag} | {sample_codes} | {'; '.join(signals) or default_sig} |"
        )

    if bundle.related_edges:
        lines.append("")
        lines.append("Cross-Scheme Associations (`ConceptRelatedEdges`):")
        for r in bundle.related_edges:
            lines.append(
                f"- `({r.from_scheme_code}, {r.from_concept_code})` -[:`{r.relation_type}`]-> "
                f"`({r.to_scheme_code}, {r.to_concept_code})`"
            )

    return "\n".join(lines)


def generate_taxonomy_seed_dml(bundle: SkosTaxonomyBundle) -> tuple[list[str], dict[str, int]]:
    """Generates topologically ordered 1-row-per-line GoogleSQL INSERT OR UPDATE statements
    for the 4 Unified SKOS tables.

    Returns:
        (statements, row_counts_by_table)
    """
    if bundle.is_empty:
        return [], {}

    stmts: list[str] = []
    counts: dict[str, int] = {}

    # 1. ConceptSchemes
    for s in bundle.schemes:
        stmts.append(
            "INSERT OR UPDATE INTO ConceptSchemes "
            "(SchemeCode, SchemeIri, PrefLabel, Definition, Creator, ScopeNote, VersionInfo) VALUES "
            f"({_sql_str(s.scheme_code)}, {_sql_str(s.scheme_iri)}, {_sql_str(s.pref_label)}, "
            f"{_sql_str(s.definition)}, {_sql_str(s.creator)}, {_sql_str(s.scope_note)}, {_sql_str(s.version_info)});"
        )
    if bundle.schemes:
        counts["ConceptSchemes"] = len(bundle.schemes)

    # 2. Concepts
    for c in bundle.concepts:
        stmts.append(
            "INSERT OR UPDATE INTO Concepts "
            "(SchemeCode, ConceptCode, ConceptIri, PrefLabel, Notations, Definition, ScopeNote, IsTopConcept, IsAssignable, ExtraAttributes) VALUES "
            f"({_sql_str(c.scheme_code)}, {_sql_str(c.concept_code)}, {_sql_str(c.concept_iri)}, "
            f"{_sql_str(c.pref_label)}, {_sql_str_array(c.notations)}, {_sql_str(c.definition)}, "
            f"{_sql_str(c.scope_note)}, {_sql_bool(c.is_top_concept)}, {_sql_bool(c.is_assignable)}, "
            f"{_sql_json(c.extra_attributes)});"
        )
    if bundle.concepts:
        counts["Concepts"] = len(bundle.concepts)

    # 3. ConceptBroaderEdges
    for b in bundle.broader_edges:
        stmts.append(
            "INSERT OR UPDATE INTO ConceptBroaderEdges (SchemeCode, ConceptCode, BroaderConceptCode) VALUES "
            f"({_sql_str(b.scheme_code)}, {_sql_str(b.concept_code)}, {_sql_str(b.broader_concept_code)});"
        )
    if bundle.broader_edges:
        counts["ConceptBroaderEdges"] = len(bundle.broader_edges)

    # 4. ConceptRelatedEdges
    for r in bundle.related_edges:
        stmts.append(
            "INSERT OR UPDATE INTO ConceptRelatedEdges "
            "(FromSchemeCode, FromConceptCode, ToSchemeCode, ToConceptCode, RelationType) VALUES "
            f"({_sql_str(r.from_scheme_code)}, {_sql_str(r.from_concept_code)}, "
            f"{_sql_str(r.to_scheme_code)}, {_sql_str(r.to_concept_code)}, {_sql_str(r.relation_type)});"
        )
    if bundle.related_edges:
        counts["ConceptRelatedEdges"] = len(bundle.related_edges)

    return stmts, counts


def write_taxonomy_seed_sql(bundle: SkosTaxonomyBundle, output_path: str) -> tuple[list[str], dict[str, int]]:
    """Writes deterministic SKOS seed DML to `output_path` (1 statement per line for load-sql)."""
    stmts, counts = generate_taxonomy_seed_dml(bundle)
    out_dir = os.path.dirname(os.path.abspath(output_path))
    if out_dir:
        os.makedirs(out_dir, exist_ok=True)
    src_desc = ", ".join(os.path.basename(p) for p in bundle.source_files) if bundle.source_files else "SKOS input"
    header = [
        "-- =============================================================================",
        "-- UNIFIED SKOS TAXONOMY SEED DML (DETERMINISTIC - GENERATED BY rdf-spanner-translator)",
        "-- =============================================================================",
        f"-- Sources: {src_desc}",
        f"-- Schemes: {len(bundle.schemes)} | Concepts: {len(bundle.concepts)} | "
        f"Broader Edges: {len(bundle.broader_edges)} | Related Edges: {len(bundle.related_edges)}",
        "-- Formatted 1-statement-per-line for streaming compaction via `rdf-spanner-translator load-sql`.",
        "-- =============================================================================",
        "",
    ]
    with open(output_path, "w", encoding="utf-8") as f:
        f.write("\n".join(header) + "\n".join(stmts) + "\n")
    return stmts, counts


def validate_taxonomy_ddl_invariants(ddl_content: str, bundle: SkosTaxonomyBundle) -> list[str]:
    """Runs deterministic zero-LLM invariant checks on a Unified SKOS DDL schema.

    Returns a list of human-readable warning/error messages (empty list == all checks passed).
    """
    if bundle.is_empty:
        return []

    from .triple_loader import parse_spanner_ddl
    from .translator import _extract_node_label_properties

    issues: list[str] = []
    parsed = parse_spanner_ddl(ddl_content)

    # 1. Check all 4 canonical SKOS physical tables exist
    for req_tbl in ("ConceptSchemes", "Concepts", "ConceptBroaderEdges", "ConceptRelatedEdges"):
        if req_tbl not in parsed.tables:
            issues.append(f"Missing canonical Unified SKOS table `{req_tbl}`.")

    # 2. Check Concepts composite PK and key columns
    if "Concepts" in parsed.tables:
        c_tbl = parsed.tables["Concepts"]
        if c_tbl.primary_keys != ["SchemeCode", "ConceptCode"]:
            issues.append(f"`Concepts` PRIMARY KEY should be (SchemeCode, ConceptCode), got ({', '.join(c_tbl.primary_keys)}).")
        for col in ("SchemeCode", "ConceptCode", "PrefLabel", "IsTopConcept", "IsAssignable"):
            if col not in c_tbl.columns:
                issues.append(f"`Concepts` missing required column `{col}`.")

    # 3. Check FK column type & length parity for all FKs targeting Concepts
    if "Concepts" in parsed.tables:
        c_tbl = parsed.tables["Concepts"]
        concepts_fk_count = 0
        for t_name, t_def in parsed.tables.items():
            if t_name in UNIFIED_SKOS_TABLES:
                continue
            for fk in t_def.foreign_keys:
                if fk.ref_table != "Concepts":
                    continue
                concepts_fk_count += 1
                if len(fk.columns) != len(fk.ref_columns):
                    issues.append(f"`{t_name}` FK to `Concepts` has mismatched column arity: {fk.columns} vs {fk.ref_columns}.")
                    continue
                for sc, rc in zip(fk.columns, fk.ref_columns):
                    if sc in t_def.columns and rc in c_tbl.columns:
                        s_col, r_col = t_def.columns[sc], c_tbl.columns[rc]
                        if s_col.sql_type != r_col.sql_type or s_col.max_length != r_col.max_length:
                            def _fmt_type(col):
                                if col.sql_type in ("STRING", "BYTES"):
                                    return f"{col.sql_type}({col.max_length if col.max_length is not None else 'MAX'})"
                                return col.sql_type
                            issues.append(
                                f"FK type/length mismatch: `{t_name}.{sc}` ({_fmt_type(s_col)}) does not match "
                                f"`Concepts.{rc}` ({_fmt_type(r_col)})."
                            )
        if concepts_fk_count == 0:
            issues.append("No domain table defines a scheme-pinned FOREIGN KEY referencing `Concepts`.")

    # 4. Check Property Graph SKOS nodes & edges
    if "Concepts" not in parsed.node_table_labels:
        issues.append("`Concepts` is not exposed as a NODE TABLE in CREATE PROPERTY GRAPH.")
    if "ConceptSchemes" not in parsed.node_table_labels:
        issues.append("`ConceptSchemes` is not exposed as a NODE TABLE in CREATE PROPERTY GRAPH.")

    edge_labels = {lbl for ed in parsed.edge_defs for lbl in ed.labels}
    if bundle.broader_edges and "BROADER" not in edge_labels:
        issues.append("SKOS taxonomy has skos:broader edges, but CREATE PROPERTY GRAPH has no `BROADER` edge label.")
    if bundle.related_edges and "RELATED" not in edge_labels:
        issues.append("SKOS taxonomy has cross-scheme associations, but CREATE PROPERTY GRAPH has no `RELATED` edge label.")

    # 5. Ensure synthetic *Scheme / *Assignable helper columns don't leak into domain node PROPERTIES
    node_props = _extract_node_label_properties(ddl_content)
    for t_name, lbls in node_props.items():
        if t_name in UNIFIED_SKOS_TABLES:
            continue
        t_def = parsed.tables.get(t_name)
        if not t_def:
            continue
        for lbl, props in lbls.items():
            for p in props:
                col = t_def.columns.get(p)
                if col and col.is_generated and (p.endswith("Scheme") or p.endswith("Assignable")):
                    issues.append(
                        f"Synthetic SKOS helper column `{p}` on `{t_name}` should not be exposed in `LABEL {lbl} PROPERTIES (...)`."
                    )

    return issues
