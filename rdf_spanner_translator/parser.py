import os
from rdflib import Graph, Namespace, RDF, OWL

SKOS = Namespace("http://www.w3.org/2004/02/skos/core#")


def validate_rdf_file(file_path: str) -> dict:
    """Parses and validates a Turtle RDF/OWL/SHACL/SKOS file.
    
    Returns a dict with metadata (classes, properties, SKOS counts, triples) or raises an exception.
    """
    if not os.path.exists(file_path):
        raise FileNotFoundError(f"Input file not found: {file_path}")
        
    g = Graph()
    try:
        # Determine format
        if file_path.endswith((".ttl", ".turtle")):
            fmt = "turtle"
        elif file_path.endswith((".xml", ".rdf")):
            fmt = "xml"
        else:
            fmt = "guess"
            
        if fmt == "guess":
            g.parse(file_path)
        else:
            g.parse(file_path, format=fmt)
    except Exception as e:
        raise ValueError(f"Failed to parse RDF file syntax: {e}")

    # Gather simple stats
    num_triples = len(g)
    
    classes = set()
    for s in g.subjects(RDF.type, OWL.Class):
        classes.add(str(s))
        
    properties = set()
    for p_type in [OWL.ObjectProperty, OWL.DatatypeProperty]:
        for s in g.subjects(RDF.type, p_type):
            properties.add(str(s))

    concept_schemes = {str(s) for s in g.subjects(RDF.type, SKOS.ConceptScheme)}
    concepts = {str(s) for s in g.subjects(RDF.type, SKOS.Concept)} | {str(s) for s in g.subjects(SKOS.inScheme, None)}
    broader_edges = sum(1 for _ in g.triples((None, SKOS.broader, None)))
    related_edges = sum(
        sum(1 for _ in g.triples((None, pred, None)))
        for pred in (SKOS.related, SKOS.broadMatch, SKOS.narrowMatch, SKOS.closeMatch, SKOS.exactMatch, SKOS.relatedMatch)
    )

    return {
        "triples": num_triples,
        "classes_count": len(classes),
        "properties_count": len(properties),
        "classes": sorted(list(classes)),
        "properties": sorted(list(properties)),
        "concept_schemes_count": len(concept_schemes),
        "concepts_count": len(concepts),
        "broader_edges_count": broader_edges,
        "related_edges_count": related_edges,
    }
