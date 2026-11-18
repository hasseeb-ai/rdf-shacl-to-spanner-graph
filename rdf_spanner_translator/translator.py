import os
import re
import html
import time
import random
from google import genai
from google.genai import types

from .config import DEFAULT_GEMINI_MODEL, FALLBACK_GEMINI_MODEL

def load_skill_instructions(skill_name: str, fallback_prompt: str = "") -> str:
    """Dynamically loads and cleans any skill instruction from skills/<skill_name>/SKILL.md.
    
    Strips YAML frontmatter block (starts and ends with ---) to extract clean Markdown instructions.
    """
    project_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    skill_path = os.path.join(project_root, "skills", skill_name, "SKILL.md")
    
    if os.path.exists(skill_path):
        try:
            with open(skill_path, "r") as f:
                content = f.read()
            # Strip YAML frontmatter block
            content_clean = re.sub(r"^---.*?---", "", content, flags=re.DOTALL)
            return content_clean.strip()
        except Exception:
            pass
            
    return fallback_prompt.strip()


def load_system_instruction() -> str:
    """Loads translation system instructions dynamically from SKILL.md."""
    fallback = (
        "You are a Cloud Spanner Graph DDL architect. Your task is to translate OWL Ontologies "
        "(in Turtle .ttl format) into a production-grade Google Cloud Spanner database schema consisting of "
        "Physical Relational DDL (CREATE TABLE statements) and Logical Labeled Property Graph DDL (CREATE PROPERTY GRAPH)."
    )
    return load_skill_instructions("owl-to-spanner-property-graph-translator", fallback)

def _get_client() -> genai.Client:
    """Initializes the GenAI client with explicit HTTP timeout.
    
    Tries GEMINI_API_KEY first (AI Studio), then falls back to Vertex AI (ADC).
    """
    # Timeout is in milliseconds (300,000 ms = 300 seconds / 5 minutes)
    http_options = types.HttpOptions(timeout=300000)
    api_key = os.environ.get("GEMINI_API_KEY")
    if api_key:
        return genai.Client(api_key=api_key, http_options=http_options)
        
    project = (
        os.environ.get("GCP_PROJECT")
        or os.environ.get("GCP_PROJECT_ID")
        or os.environ.get("GOOGLE_CLOUD_PROJECT")
        or os.environ.get("GCLOUD_PROJECT")
    )
    if not project:
        for spanner_uri_var in ("SPANNER_INSTANCE", "SPANNER_DATABASE"):
            uri_val = os.environ.get(spanner_uri_var, "")
            parts = uri_val.strip().split("/")
            if len(parts) >= 2 and parts[0] == "projects" and parts[1]:
                project = parts[1]
                break

    location = (
        os.environ.get("GCP_LOCATION")
        or os.environ.get("GOOGLE_CLOUD_LOCATION")
        or "global"
    )
    
    try:
        return genai.Client(vertexai=True, project=project, location=location, http_options=http_options)
    except Exception as e:
        raise ValueError(
            "Gemini Client initialization failed. Please set the GEMINI_API_KEY "
            "environment variable for Google AI Studio, or configure Google Application "
            "Default Credentials (ADC) for Vertex AI."
        ) from e

def _generate_with_retry(client: genai.Client, model: str, contents, config: types.GenerateContentConfig, max_retries: int = 3):
    """Executes client.models.generate_content with exponential backoff on transient errors, falling back to FALLBACK_GEMINI_MODEL if needed."""
    models_to_try = [model]
    if FALLBACK_GEMINI_MODEL and FALLBACK_GEMINI_MODEL != model:
        models_to_try.append(FALLBACK_GEMINI_MODEL)
        
    last_exception = None
    for current_model in models_to_try:
        delay = 2.0
        for attempt in range(1, max_retries + 1):
            try:
                return client.models.generate_content(
                    model=current_model,
                    contents=contents,
                    config=config,
                )
            except Exception as e:
                last_exception = e
                err_str = str(e).lower()
                is_transient = (
                    "503" in err_str or 
                    "429" in err_str or 
                    "unavailable" in err_str or 
                    "resource_exhausted" in err_str or
                    "timeout" in err_str or
                    "timed out" in err_str or
                    "readtimeout" in err_str or
                    "connecterror" in err_str or
                    "connection" in err_str
                )
                if is_transient and attempt < max_retries:
                    sleep_time = delay + random.uniform(0.5, 1.5)
                    time.sleep(sleep_time)
                    delay *= 2
                    continue
                # Break to try fallback model if available
                break
                
    if last_exception:
        raise last_exception


def translate_ontology(ttl_content: str, shacl_content: str = None, model_name: str = DEFAULT_GEMINI_MODEL) -> str:
    """Translates OWL ontology to Spanner Graph DDL using Gemini, optionally guided by SHACL shapes."""
    client = _get_client()
    
    prompt = f"""Please translate the following OWL Ontology in Turtle syntax to Google Cloud Spanner DDL:

```turtle
{ttl_content}
```
"""
    if shacl_content:
        prompt += f"""
Additionally, apply constraints from the following SHACL Shapes (in Turtle syntax) to define physical column types (e.g. datatypes, nullability, cardinalities) and property graph elements:

```turtle
{shacl_content}
```
"""
    prompt += """
Ensure you follow the Spanner Graph DDL rules and output a single unified SQL code block.
"""
    
    response = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction=load_system_instruction(),
            temperature=0.0,
        )
    )
    
    return clean_ddl_response(response.text)

def self_correct_ddl(ttl_content: str, invalid_ddl: str, error_message: str, shacl_content: str = None, model_name: str = DEFAULT_GEMINI_MODEL) -> str:
    """Uses Gemini to correct DDL that failed validation, optionally guided by SHACL shapes."""
    client = _get_client()
    
    prompt = f"""The generated Cloud Spanner DDL failed validation with the following error:
{error_message}

Here is the original OWL Ontology:
```turtle
{ttl_content}
```
"""
    if shacl_content:
        prompt += f"""
Here are the SHACL Shapes:
```turtle
{shacl_content}
```
"""
    prompt += f"""
Here is the invalid DDL that was generated:
```sql
{invalid_ddl}
```

Analyze the error, fix the root cause, and output the corrected DDL containing BOTH the table definitions and the CREATE PROPERTY GRAPH statement.
"""
    
    response = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction=load_system_instruction(),
            temperature=0.0,
        )
    )
    
    return clean_ddl_response(response.text)

def _sanitize_label_synonyms(ddl: str) -> str:
    """Ensures all entries in `synonyms = [...]` inside DEFAULT LABEL OPTIONS are single-word strings
    without ontology namespace prefixes (e.g. strips 'te:nodeHasEndpoint' and multi-word phrases)."""
    def _clean_match(m: re.Match) -> str:
        prefix = m.group(1)
        inner = m.group(2)
        suffix = m.group(3)
        raw_items = re.findall(r'"([^"]*)"|\'([^\']*)\'', inner)
        cleaned: list[str] = []
        seen: set[str] = set()
        for dbl, sgl in raw_items:
            val = (dbl or sgl).strip()
            if not val or ":" in val:
                continue
            # Keep single-word tokens only (if multi-word, take individual meaningful words)
            words = [w.strip(".,;()[]") for w in val.split() if w.strip(".,;()[]")]
            if len(words) == 1:
                w_low = words[0].lower()
                if w_low not in seen:
                    seen.add(w_low)
                    cleaned.append(words[0])
        if not cleaned:
            return m.group(0)
        formatted = ", ".join(f'"{w}"' for w in cleaned)
        return f"{prefix}{formatted}{suffix}"

    return re.sub(
        r"(synonyms\s*=\s*(?:ARRAY\s*)?\[)([^\]]*)(\])",
        _clean_match,
        ddl,
        flags=re.IGNORECASE,
    )


def clean_ddl_response(text: str) -> str:
    """Extracts SQL code blocks from the Gemini response and sanitizes label synonyms."""
    match = re.search(r"```sql\s*(.*?)\s*```", text, re.DOTALL | re.IGNORECASE)
    if match:
        return _sanitize_label_synonyms(match.group(1).strip())
    match_any = re.search(r"```\s*(.*?)\s*```", text, re.DOTALL)
    if match_any:
        return _sanitize_label_synonyms(match_any.group(1).strip())
    return _sanitize_label_synonyms(text.strip())


def clean_html_response(text: str) -> str:
    """Extracts HTML code blocks if wrapped in markdown fences, otherwise returns text."""
    match = re.search(r"```(?:html)?\s*(<!DOCTYPE\s+html.*?)```", text, re.DOTALL | re.IGNORECASE)
    if match:
        return match.group(1).strip()
    match_html_tag = re.search(r"(<!DOCTYPE\s+html.*)", text, re.DOTALL | re.IGNORECASE)
    if match_html_tag:
        return match_html_tag.group(1).strip()
    return text.strip()


def load_validation_system_instruction() -> str:
    """Loads semantic validation system instructions dynamically from SKILL.md."""
    fallback = (
        "You are a Cloud Spanner Graph Semantic Auditor. Evaluate the generated Spanner DDL "
        "against the source OWL ontology and SHACL shapes, producing an executive one-pager validation report in HTML."
    )
    return load_skill_instructions("spanner-graph-semantic-validator", fallback)


def _inject_raw_artifacts_section(html_report: str, ttl_content: str, ddl_content: str, shacl_content: str = None) -> str:
    """Programmatically injects or ensures the collapsible Section 5 Raw Artifacts Inspector is present with exact code content."""
    shacl_block = html.escape(shacl_content) if shacl_content else "No companion SHACL shapes defined (Unconstrained OWL translation)."
    escaped_ttl = html.escape(ttl_content)
    escaped_ddl = html.escape(ddl_content)
    
    section_5_html = f"""
    <!-- 5. Raw Artifacts & DDL Inspector (Programmatically Injected for 100% Fidelity) -->
    <h2>5. Raw Artifacts &amp; DDL Inspector</h2>
    <p style="color:var(--muted); font-size:13px; margin-top:-4px;">Click any section below to expand and view the complete source RDF ontology, companion SHACL shapes, or generated Google Cloud Spanner DDL.</p>

    <details class="code-details">
      <summary>📄 View Raw Source OWL Ontology (.ttl)</summary>
      <div class="code-container">
        <pre><code>{escaped_ttl}</code></pre>
      </div>
    </details>

    <details class="code-details">
      <summary>📄 View Companion SHACL Shapes (.ttl)</summary>
      <div class="code-container">
        <pre><code>{shacl_block}</code></pre>
      </div>
    </details>

    <details class="code-details">
      <summary>📄 View Generated Spanner Relational &amp; Graph DDL (.sql)</summary>
      <div class="code-container">
        <pre><code>{escaped_ddl}</code></pre>
      </div>
    </details>
"""
    # Replace existing section 5 or inject before closing tags
    if "<h2>5. Raw Artifacts" in html_report:
        prefix = html_report.split("<h2>5. Raw Artifacts")[0]
        return prefix.rstrip() + "\n" + section_5_html + "\n  </div>\n</body>\n</html>"
    elif "</div>\n</body>" in html_report:
        return html_report.replace("</div>\n</body>", section_5_html + "\n  </div>\n</body>")
    elif "</body>" in html_report:
        return html_report.replace("</body>", section_5_html + "\n</body>")
    else:
        return html_report + section_5_html


def _sanitize_mermaid_diagram(html_report: str) -> str:
    """Sanitizes the Mermaid diagram block in the HTML report to guarantee valid syntax."""
    match = re.search(r'(<div class=["\']mermaid["\']>)(.*?)(</div>)', html_report, re.DOTALL)
    if not match:
        return html_report
        
    prefix = match.group(1)
    mermaid_code = match.group(2)
    suffix = match.group(3)
    
    lines = mermaid_code.strip().splitlines()
    cleaned_lines = []
    
    is_flowchart = any("flowchart" in l.lower() or "graph" in l.lower() for l in lines)
    
    for line in lines:
        l = line
        if is_flowchart:
            # Fix classDiagram arrows mistakenly used in flowchart
            l = re.sub(r'<\s*\|\s*--\s*', '-->|rdfs:subClassOf| ', l)
            l = re.sub(r'<\s*\|\s*\.\.\s*', '-.->|Table-Per-Concrete| ', l)
            l = re.sub(r'--\s*\|\s*>', '--> ', l)
            l = re.sub(r'\.\.\s*\|\s*>', '-.-> ', l)
        cleaned_lines.append(l)
        
    cleaned_mermaid = "\n".join(cleaned_lines)
    return html_report[:match.start()] + prefix + "\n" + cleaned_mermaid + "\n    " + suffix + html_report[match.end():]


def audit_spanner_schema(
    ttl_content: str, 
    ddl_content: str, 
    shacl_content: str = None, 
    model_name: str = DEFAULT_GEMINI_MODEL
) -> str:
    """Evaluates generated Spanner DDL against source OWL/SHACL using the validation skill."""
    client = _get_client()
    
    prompt = f"""Please perform a rigorous semantic validation of the following generated Cloud Spanner DDL against the source OWL Ontology and SHACL shapes.

### Source OWL Ontology (Turtle .ttl):
```turtle
{ttl_content}
```
"""
    if shacl_content:
        prompt += f"""
### Companion SHACL Shapes:
```turtle
{shacl_content}
```
"""
    prompt += f"""
### Generated Cloud Spanner DDL:
```sql
{ddl_content}
```

Evaluate the translation across all 7 dimensions specified in your instructions. Format your evaluation strictly as the 5-Section Validation Report & Graph Mapping Guide in standalone HTML. Note: Generate Sections 1 through 4 (Header/KPIs, Visual Diagram, Node Mapping, Relationship Mapping, GQL Cheatsheet & Invariants). Section 5 (Raw Artifacts Inspector) is automatically injected by the system.
"""
    
    response = _generate_with_retry(
        client=client,
        model=model_name,
        contents=prompt,
        config=types.GenerateContentConfig(
            system_instruction=load_validation_system_instruction(),
            temperature=0.0,
        )
    )
    
    cleaned_html = clean_html_response(response.text)
    sanitized_html = _sanitize_mermaid_diagram(cleaned_html)
    return _inject_raw_artifacts_section(sanitized_html, ttl_content, ddl_content, shacl_content)


def extract_validation_score(report_text: str) -> tuple[str, str]:
    """Extracts the validation status and score from the generated report (HTML or Markdown).
    
    Returns:
        (status, score_str) e.g. ("PASS", "100%") or ("WARN", "92%") or ("FAIL", "75%")
    """
    status = "UNKNOWN"
    score = "N/A"

    # Restrict status scanning to the report header/body before Raw Artifacts injection
    # so domain identifiers like `CAN_FAIL` in DDL/OWL don't trigger false FAIL matches.
    header_text = report_text.split("Raw Artifacts &amp; DDL Inspector")[0]

    badge_match = re.search(
        r'<div[^>]*class=["\'][^"\']*status-badge([^"\']*)["\'][^>]*>(.*?)</div>',
        header_text,
        re.IGNORECASE | re.DOTALL,
    )
    if badge_match:
        badge_classes = badge_match.group(1).lower()
        badge_content = badge_match.group(2)
        if "fail" in badge_classes or "FAIL" in badge_content or "🔴" in badge_content:
            status = "FAIL"
        elif "warn" in badge_classes or "WARN" in badge_content or "🟡" in badge_content:
            status = "WARN"
        elif "PASS" in badge_content or "VALIDATED" in badge_content or "🟢" in badge_content:
            status = "PASS"
    else:
        # Fallback for Markdown or non-badge reports
        if "PASS" in header_text or "VALIDATED" in header_text or "🟢" in header_text:
            status = "PASS"
        if "WARN" in header_text or "🟡" in header_text:
            status = "WARN"
        if (
            "FAIL" in header_text
            and "CAN_FAIL" not in header_text
            and "0 Failed" not in header_text
            and "failed: 0" not in header_text.lower()
            and "0 schema warnings" not in header_text.lower()
        ):
            status = "FAIL"

    # Extract percentage score
    score_match = re.search(r"(\d+(?:\.\d+)?%)\s*(?:VALIDATED|Score|PASS|WARN|FAIL)", header_text, re.IGNORECASE)
    if not score_match:
        score_match = re.search(r"status-badge[^\n<]*?(\d+(?:\.\d+)?%)", header_text, re.IGNORECASE)
    if not score_match:
        score_match = re.search(r"\|\s*Total[^\n]+\|\s*(\d+(?:\.\d+)?%)\s*\|", header_text, re.IGNORECASE)
    if not score_match:
        score_match = re.search(r"(?:<td>|Score\s*:?\s*)(\d+(?:\.\d+)?%)", header_text, re.IGNORECASE)
    if not score_match:
        score_match = re.search(r"(\d+(?:\.\d+)?%)", header_text)

    if score_match:
        score = score_match.group(1)

    return status, score

