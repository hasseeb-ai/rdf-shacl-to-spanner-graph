import os
import re
import time
import json
from typing import Callable
import httpx
from .config import (
    DEFAULT_MCP_URL,
    DEFAULT_EMULATOR_HOST,
    DEFAULT_EMULATOR_PROJECT,
    DEFAULT_EMULATOR_INSTANCE,
)

_CACHED_ACCESS_TOKEN: str | None = None
_CACHED_TOKEN_TIMESTAMP: float = 0.0
_TOKEN_CACHE_TTL_SECONDS: float = 1800.0  # 30 minutes


def get_google_access_token(timeout: float = 5.0, force_refresh: bool = False) -> str | None:
    """Helper to retrieve active Google Cloud Access Token using Application Default Credentials (ADC) or gcloud."""
    global _CACHED_ACCESS_TOKEN, _CACHED_TOKEN_TIMESTAMP
    now = time.time()
    if not force_refresh and _CACHED_ACCESS_TOKEN and (now - _CACHED_TOKEN_TIMESTAMP) < _TOKEN_CACHE_TTL_SECONDS:
        return _CACHED_ACCESS_TOKEN

    try:
        import google.auth
        import google.auth.transport.requests
        import requests

        class TimeoutSession(requests.Session):
            def request(self, *args, **kwargs):
                kwargs.setdefault("timeout", timeout)
                return super().request(*args, **kwargs)

        credentials, project = google.auth.default()
        if not credentials.valid or credentials.expired or force_refresh:
            auth_req = google.auth.transport.requests.Request(session=TimeoutSession())
            credentials.refresh(auth_req)
        if credentials.token:
            _CACHED_ACCESS_TOKEN = credentials.token
            _CACHED_TOKEN_TIMESTAMP = time.time()
            return _CACHED_ACCESS_TOKEN
    except Exception:
        pass

    try:
        import subprocess
        res = subprocess.run(
            ["gcloud", "auth", "print-access-token"],
            capture_output=True,
            text=True,
            timeout=timeout
        )
        if res.returncode == 0 and res.stdout.strip():
            _CACHED_ACCESS_TOKEN = res.stdout.strip()
            _CACHED_TOKEN_TIMESTAMP = time.time()
            return _CACHED_ACCESS_TOKEN
    except Exception:
        pass

    return None

def _normalize_emulator_url(host: str | None) -> str:
    """Ensures emulator host has http:// prefix and default REST port (9020) if needed."""
    h = host or os.getenv("SPANNER_EMULATOR_HOST") or DEFAULT_EMULATOR_HOST or "http://localhost:9020"
    if not h.startswith("http://") and not h.startswith("https://"):
        h = f"http://{h}"
    return h.rstrip("/")

def ensure_emulator_instance(
    emulator_url: str | None = None,
    project_id: str = DEFAULT_EMULATOR_PROJECT,
    instance_id: str = DEFAULT_EMULATOR_INSTANCE,
    timeout: float = 10.0
) -> tuple[bool, str]:
    """Ensures the test instance exists in the local Cloud Spanner Emulator."""
    base_url = _normalize_emulator_url(emulator_url)
    inst_url = f"{base_url}/v1/projects/{project_id}/instances/{instance_id}"
    
    try:
        r = httpx.get(inst_url, timeout=timeout)
        if r.status_code == 200:
            return True, "Instance exists"
    except Exception as e:
        return False, f"Cannot connect to Spanner Emulator at {base_url}. Ensure it is running (e.g. docker run -p 9020:9020 gcr.io/cloud-spanner-emulator/emulator): {e}"
        
    create_url = f"{base_url}/v1/projects/{project_id}/instances"
    payload = {
        "instanceId": instance_id,
        "instance": {
            "name": f"projects/{project_id}/instances/{instance_id}",
            "config": f"projects/{project_id}/instanceConfigs/emulator-config",
            "displayName": "Emulator Test Instance",
            "nodeCount": 1
        }
    }
    try:
        r = httpx.post(create_url, json=payload, timeout=timeout)
        if r.status_code in (200, 201):
            return True, "Instance created successfully"
        return False, f"Failed to create emulator instance: {r.text}"
    except Exception as e:
        return False, f"Failed to create emulator instance at {base_url}: {e}"

def _resolve_emulator_db_resource(database_path: str | None) -> tuple[str, str, str, str]:
    """Resolves (project_id, instance_id, db_id, full_db_resource) for Emulator calls."""
    project_id = DEFAULT_EMULATOR_PROJECT
    instance_id = DEFAULT_EMULATOR_INSTANCE
    db_id = "test_db"

    if database_path:
        parts = database_path.strip("/").split("/")
        if len(parts) >= 6 and parts[0] == "projects" and parts[2] == "instances" and parts[4] == "databases":
            project_id = parts[1]
            instance_id = parts[3]
            db_id = parts[5]
        elif "/" not in database_path.strip("/"):
            db_id = database_path.strip("/")

    full_resource = f"projects/{project_id}/instances/{instance_id}/databases/{db_id}"
    return project_id, instance_id, db_id, full_resource


def validate_ddl_on_emulator(
    ddl: str,
    emulator_url: str | None = None,
    database_path: str | None = None,
    timeout: float = 60.0
) -> tuple[bool, str]:
    """Validates DDL syntax by executing on local Cloud Spanner Emulator via REST API."""
    base_url = _normalize_emulator_url(emulator_url)
    project_id, instance_id, db_id, full_db = _resolve_emulator_db_resource(database_path)

    inst_ok, inst_msg = ensure_emulator_instance(base_url, project_id, instance_id, timeout=10.0)
    if not inst_ok:
        return False, inst_msg

    statements = [s.strip() for s in ddl.split(";") if s.strip()]
    db_url = f"{base_url}/v1/projects/{project_id}/instances/{instance_id}/databases"

    payload = {
        "createStatement": f"CREATE DATABASE `{db_id}`",
        "extraStatements": statements
    }

    try:
        r = httpx.post(db_url, json=payload, timeout=timeout)
        if r.status_code in (200, 201):
            return True, "DDL validated successfully on Cloud Spanner Emulator"

        # If database already exists (HTTP 409), apply statements via PATCH /ddl
        if r.status_code == 409:
            patch_url = f"{base_url}/v1/{full_db}/ddl"
            patch_resp = httpx.patch(patch_url, json={"statements": statements}, timeout=timeout)
            if patch_resp.status_code in (200, 201):
                return True, "DDL updated and validated successfully on Cloud Spanner Emulator"
            r = patch_resp

        try:
            res_json = r.json()
            err = res_json.get("error", {}).get("message") or r.text
        except Exception:
            err = r.text
        return False, f"Spanner Emulator DDL Error: {err}"
    except Exception as e:
        return False, f"Connection to Spanner Emulator failed: {e}"


def _resolve_spanner_rest_target(
    database_path: str | None,
    use_emulator: bool = False,
    emulator_url: str | None = None,
) -> tuple[str, str, dict[str, str], str | None]:
    """Returns (base_url, full_db_resource, headers, error_msg) for Cloud Spanner or Emulator REST v1."""
    is_emu = use_emulator or bool(os.getenv("SPANNER_EMULATOR_HOST"))
    if is_emu:
        base_url = _normalize_emulator_url(emulator_url)
        _, _, _, full_db = _resolve_emulator_db_resource(database_path)
        return base_url, full_db, {"Content-Type": "application/json"}, None

    if not database_path:
        return "", "", {}, "Database path is required for Cloud Spanner execution"
    full_db = database_path.strip("/")
    token = get_google_access_token()
    if not token:
        return "", "", {}, "Unable to retrieve Google Cloud access token (run 'gcloud auth application-default login')"
    headers = {
        "Authorization": f"Bearer {token}",
        "Content-Type": "application/json",
    }
    return "https://spanner.googleapis.com", full_db, headers, None


def _to_upsert_sql(stmt: str) -> str:
    """Converts an INSERT INTO statement into an idempotent INSERT OR UPDATE INTO statement."""
    return re.sub(r"^\s*INSERT\s+INTO\b", "INSERT OR UPDATE INTO", stmt, count=1, flags=re.IGNORECASE)


def execute_sql_on_spanner(
    statement: str,
    database_path: str | None = None,
    use_emulator: bool = False,
    emulator_url: str | None = None,
    timeout: float = 60.0,
    client: httpx.Client | None = None,
    session_name: str | None = None,
) -> tuple[bool, str]:
    """Executes a SQL/GQL query or a single DML statement on Cloud Spanner or Spanner Emulator via REST v1."""
    stmt_clean = statement.strip().rstrip(";").strip()
    if not stmt_clean:
        return True, "Empty statement skipped"

    base_url, full_db, headers, target_err = _resolve_spanner_rest_target(
        database_path=database_path,
        use_emulator=use_emulator,
        emulator_url=emulator_url,
    )
    if target_err:
        return False, target_err

    owns_client = client is None
    http_client = client or httpx.Client(headers=headers, timeout=timeout)
    created_session = False

    try:
        if not session_name:
            sessions_url = f"{base_url}/v1/{full_db}/sessions"
            sess_resp = http_client.post(sessions_url, json={})
            if sess_resp.status_code not in (200, 201):
                return False, f"Spanner session creation failed ({sess_resp.status_code}): {sess_resp.text}"
            session_name = sess_resp.json().get("name")
            if not session_name:
                return False, "Spanner did not return a valid session name"
            created_session = True

        first_token = stmt_clean.split(None, 1)[0].upper()
        is_dml = first_token in ("INSERT", "UPDATE", "DELETE")

        if is_dml:
            for attempt in range(2):
                sql_to_run = stmt_clean if attempt == 0 else _to_upsert_sql(stmt_clean)
                begin_url = f"{base_url}/v1/{session_name}:beginTransaction"
                tx_resp = http_client.post(begin_url, json={"options": {"readWrite": {}}})
                if tx_resp.status_code != 200:
                    return False, f"Spanner beginTransaction failed: {tx_resp.text}"
                tx_id = tx_resp.json().get("id")

                exec_url = f"{base_url}/v1/{session_name}:executeSql"
                exec_payload = {
                    "transaction": {"id": tx_id},
                    "sql": sql_to_run,
                    "seqno": 1,
                }
                exec_resp = http_client.post(exec_url, json=exec_payload)
                if exec_resp.status_code != 200:
                    try:
                        err = exec_resp.json().get("error", {}).get("message") or exec_resp.text
                    except Exception:
                        err = exec_resp.text
                    if attempt == 0 and ("already exists" in err.lower() or exec_resp.status_code == 409):
                        continue
                    return False, f"Spanner DML Error: {err}"

                commit_url = f"{base_url}/v1/{session_name}:commit"
                commit_resp = http_client.post(commit_url, json={"transactionId": tx_id})
                if commit_resp.status_code != 200:
                    try:
                        err = commit_resp.json().get("error", {}).get("message") or commit_resp.text
                    except Exception:
                        err = commit_resp.text
                    if attempt == 0 and ("already exists" in err.lower() or commit_resp.status_code == 409):
                        continue
                    return False, f"Spanner Commit Error: {err}"

                row_count = exec_resp.json().get("stats", {}).get("rowCountExact", 1)
                return True, f"DML executed successfully (rows affected: {row_count})"

            return False, "Spanner DML failed after upsert retry"

        else:
            # Read-only SQL / GQL query
            exec_url = f"{base_url}/v1/{session_name}:executeSql"
            exec_resp = http_client.post(exec_url, json={"sql": stmt_clean})
            if exec_resp.status_code != 200:
                try:
                    err = exec_resp.json().get("error", {}).get("message") or exec_resp.text
                except Exception:
                    err = exec_resp.text
                return False, f"Spanner Query Error: {err}"

            res_data = exec_resp.json()
            fields = (
                res_data.get("metadata", {})
                .get("rowType", {})
                .get("fields", [])
            )
            col_names = [f.get("name", f"col_{i}") for i, f in enumerate(fields)]
            rows = res_data.get("rows", [])
            formatted_rows = []
            for r_vals in rows:
                row_dict = {
                    col_names[i] if i < len(col_names) else f"col_{i}": val
                    for i, val in enumerate(r_vals)
                }
                formatted_rows.append(row_dict)
            return True, json.dumps(formatted_rows, indent=2)
    except Exception as e:
        return False, f"Spanner SQL execution failed: {e}"
    finally:
        if created_session and session_name:
            try:
                http_client.delete(f"{base_url}/v1/{session_name}")
            except Exception:
                pass
        if owns_client:
            http_client.close()


def execute_sql_on_emulator(
    statement: str,
    database_path: str | None = None,
    emulator_url: str | None = None,
    timeout: float = 60.0
) -> tuple[bool, str]:
    """Executes a SQL/GQL query or a single DML statement on the local Cloud Spanner Emulator."""
    return execute_sql_on_spanner(
        statement=statement,
        database_path=database_path,
        use_emulator=True,
        emulator_url=emulator_url,
        timeout=timeout,
    )


def decompose_multi_row_insert(stmt: str) -> list[str]:
    """Decomposes a multi-row INSERT statement into individual single-row INSERT statements.
    Useful for isolated error diagnosis and granular retries if a multi-row statement fails.
    """
    cleaned = stmt.strip().rstrip(";")
    m = re.match(
        r"^(INSERT(?:\s+OR\s+UPDATE)?\s+INTO\s+[A-Za-z0-9_]+\s*\([^)]+\)\s*VALUES)\s*(.*)$",
        cleaned,
        re.IGNORECASE | re.DOTALL,
    )
    if not m:
        return [cleaned + ";"]
    prefix, vals_blob = m.group(1), m.group(2).strip()

    tuples: list[str] = []
    current: list[str] = []
    in_str = False
    in_arr = False
    escape = False
    paren_depth = 0

    for ch in vals_blob:
        if escape:
            current.append(ch)
            escape = False
            continue
        if ch == "\\":
            current.append(ch)
            escape = True
            continue
        if ch == "'":
            in_str = not in_str
            current.append(ch)
            continue
        if not in_str:
            if ch == "[":
                in_arr = True
            elif ch == "]":
                in_arr = False
            elif ch == "(":
                paren_depth += 1
            elif ch == ")":
                paren_depth -= 1
                if paren_depth == 0:
                    current.append(ch)
                    tuples.append("".join(current).strip())
                    current = []
                    continue
        if paren_depth > 0:
            current.append(ch)

    if not tuples:
        return [cleaned + ";"]
    return [f"{prefix} {t};" for t in tuples]


def execute_batch_dml_on_spanner(
    statements: list[str],
    database_path: str | None = None,
    use_emulator: bool = False,
    emulator_url: str | None = None,
    batch_size: int = 25,
    timeout: float = 60.0,
    progress_callback: Callable[[int, int, int], None] | None = None,
) -> tuple[int, list[tuple[int, str, str]]]:
    """Executes DML statements in batches on Cloud Spanner or Spanner Emulator via REST v1 :executeBatchDml.

    Features:
    - High-throughput execution with multi-row and single-row statements
    - Automatic session creation and renewal on session expiration
    - Transient retry with exponential backoff on ABORTED (code 10) or 409 conflict
    - Granular statement decomposition on failure to preserve all passing rows

    Returns:
        (succeeded_count, failures) where failures is a list of (stmt_index, stmt, error_msg).
    """
    clean_stmts = [
        (idx, s.strip().rstrip(";").strip())
        for idx, s in enumerate(statements)
        if s.strip().rstrip(";").strip()
    ]
    if not clean_stmts:
        return 0, []

    base_url, full_db, headers, target_err = _resolve_spanner_rest_target(
        database_path=database_path,
        use_emulator=use_emulator,
        emulator_url=emulator_url,
    )
    if target_err:
        return 0, [(idx, s, target_err) for idx, s in clean_stmts]

    succeeded = 0
    failures: list[tuple[int, str, str]] = []
    session_name: str | None = None

    def _ensure_session(c: httpx.Client) -> str | None:
        nonlocal session_name
        if session_name:
            return session_name
        sessions_url = f"{base_url}/v1/{full_db}/sessions"
        try:
            sess_resp = c.post(sessions_url, json={})
            if sess_resp.status_code in (200, 201):
                session_name = sess_resp.json().get("name")
                return session_name
        except Exception:
            pass
        return None

    import random

    with httpx.Client(headers=headers, timeout=timeout) as client:
        session_name = _ensure_session(client)
        if not session_name:
            err = "Failed to establish active Cloud Spanner session"
            return 0, [(idx, s, err) for idx, s in clean_stmts]

        try:
            total = len(clean_stmts)
            for start in range(0, total, batch_size):
                chunk = clean_stmts[start:start + batch_size]
                batch_ok = False
                max_attempts = 6

                for attempt in range(max_attempts):
                    tx_id: str | None = None
                    cur_session: str | None = None
                    try:
                        cur_session = _ensure_session(client)
                        if not cur_session:
                            break
                        begin_url = f"{base_url}/v1/{cur_session}:beginTransaction"
                        tx_resp = client.post(begin_url, json={"options": {"readWrite": {}}})
                        if tx_resp.status_code == 401 and not use_emulator:
                            _, _, new_headers, _ = _resolve_spanner_rest_target(
                                database_path=database_path,
                                use_emulator=use_emulator,
                                emulator_url=emulator_url,
                            )
                            client.headers.update(new_headers)
                            tx_resp = client.post(begin_url, json={"options": {"readWrite": {}}})
                        if tx_resp.status_code in (404, 400) and "session" in tx_resp.text.lower():
                            session_name = None
                            cur_session = _ensure_session(client)
                            if not cur_session:
                                break
                            begin_url = f"{base_url}/v1/{cur_session}:beginTransaction"
                            tx_resp = client.post(begin_url, json={"options": {"readWrite": {}}})

                        if tx_resp.status_code in (429, 500, 502, 503, 504):
                            time.sleep(min(15.0, 0.25 * (2 ** attempt)) * random.uniform(0.75, 1.25))
                            continue
                        if tx_resp.status_code != 200:
                            time.sleep(0.15 * (2 ** attempt))
                            continue

                        tx_id = tx_resp.json().get("id")
                        batch_url = f"{base_url}/v1/{cur_session}:executeBatchDml"
                        stmts_payload = [
                            {"sql": s if attempt == 0 else _to_upsert_sql(s)}
                            for _, s in chunk
                        ]
                        batch_payload = {
                            "transaction": {"id": tx_id},
                            "statements": stmts_payload,
                            "seqno": 1,
                        }
                        b_resp = client.post(batch_url, json=batch_payload)
                        if b_resp.status_code == 200:
                            b_json = b_resp.json()
                            status_obj = b_json.get("status", {})
                            status_code = status_obj.get("code", 0)
                            status_msg = status_obj.get("message", "")

                            if status_code == 0:
                                commit_url = f"{base_url}/v1/{cur_session}:commit"
                                c_resp = client.post(commit_url, json={"transactionId": tx_id})
                                if c_resp.status_code == 200:
                                    succeeded += len(chunk)
                                    batch_ok = True
                                    tx_id = None
                                    break
                                if c_resp.status_code in (409, 400, 429, 500, 502, 503, 504):
                                    time.sleep(min(15.0, 0.2 * (2 ** attempt)) * random.uniform(0.75, 1.25))
                                    continue
                            elif status_code in (6, 10, 14) or any(
                                k in status_msg.lower() for k in ("already exists", "aborted", "unavailable", "deadline")
                            ):
                                time.sleep(min(15.0, 0.2 * (2 ** attempt)) * random.uniform(0.75, 1.25))
                                continue
                        elif b_resp.status_code == 404 and "session" in b_resp.text.lower():
                            session_name = None
                            tx_id = None
                            continue
                        elif b_resp.status_code in (409, 400, 429, 500, 502, 503, 504):
                            time.sleep(min(15.0, 0.2 * (2 ** attempt)) * random.uniform(0.75, 1.25))
                            continue
                        break
                    except (httpx.TransportError, httpx.TimeoutException, OSError):
                        time.sleep(min(15.0, 0.3 * (2 ** attempt)) * random.uniform(0.75, 1.25))
                    except Exception:
                        time.sleep(0.2 * (2 ** attempt))
                    finally:
                        if tx_id and cur_session and not batch_ok:
                            try:
                                client.post(f"{base_url}/v1/{cur_session}:rollback", json={"transactionId": tx_id})
                            except Exception:
                                pass

                # Fallback to granular statement execution on batch failure
                if not batch_ok:
                    cur_sess = _ensure_session(client)
                    for idx, stmt in chunk:
                        sub_stmts = decompose_multi_row_insert(stmt)
                        all_sub_ok = True
                        for sub_s in sub_stmts:
                            ok, msg = execute_sql_on_spanner(
                                statement=sub_s,
                                database_path=database_path,
                                use_emulator=use_emulator,
                                emulator_url=emulator_url,
                                timeout=timeout,
                                client=client,
                                session_name=cur_sess,
                            )
                            if not ok:
                                all_sub_ok = False
                                failures.append((idx, sub_s, msg))
                        if all_sub_ok:
                            succeeded += 1

                if progress_callback:
                    progress_callback(min(start + len(chunk), total), total, succeeded)
        finally:
            if session_name:
                try:
                    client.delete(f"{base_url}/v1/{session_name}")
                except Exception:
                    pass

    return succeeded, failures


def execute_batch_dml_on_emulator(
    statements: list[str],
    database_path: str | None = None,
    emulator_url: str | None = None,
    batch_size: int = 50,
    timeout: float = 60.0
) -> tuple[int, list[tuple[int, str, str]]]:
    """Executes DML statements in batches on the Cloud Spanner Emulator."""
    return execute_batch_dml_on_spanner(
        statements=statements,
        database_path=database_path,
        use_emulator=True,
        emulator_url=emulator_url,
        batch_size=batch_size,
        timeout=timeout,
    )

def drop_emulator_database(
    database_path: str,
    emulator_url: str | None = None,
    timeout: float = 10.0
) -> tuple[bool, str]:
    """Deletes an ephemeral database on Cloud Spanner Emulator."""
    base_url = _normalize_emulator_url(emulator_url)
    project_id = DEFAULT_EMULATOR_PROJECT
    instance_id = DEFAULT_EMULATOR_INSTANCE
    db_id = database_path
    
    if database_path.startswith("projects/"):
        parts = database_path.split("/")
        if len(parts) >= 6:
            project_id = parts[1]
            instance_id = parts[3]
            db_id = parts[5]
            
    del_url = f"{base_url}/v1/projects/{project_id}/instances/{instance_id}/databases/{db_id}"
    try:
        r = httpx.delete(del_url, timeout=timeout)
        if r.status_code in (200, 204, 404):
            return True, "Database deleted from emulator"
        return False, f"Failed to delete emulator database: {r.text}"
    except Exception as e:
        return False, str(e)

def list_emulator_databases(
    emulator_url: str | None = None,
    project_id: str = DEFAULT_EMULATOR_PROJECT,
    instance_id: str = DEFAULT_EMULATOR_INSTANCE,
    timeout: float = 10.0
) -> tuple[list[str], str | None]:
    """Lists all database IDs on Cloud Spanner Emulator."""
    base_url = _normalize_emulator_url(emulator_url)
    url = f"{base_url}/v1/projects/{project_id}/instances/{instance_id}/databases"
    try:
        r = httpx.get(url, timeout=timeout)
        if r.status_code == 200:
            data = r.json()
            databases = data.get("databases", [])
            db_ids = [db["name"].split("/")[-1] for db in databases if "name" in db]
            return db_ids, None
        return [], r.text
    except Exception as e:
        return [], str(e)

def call_spanner_mcp_tool(
    mcp_url: str,
    tool_name: str,
    arguments: dict,
    timeout: float = 120.0
) -> tuple[bool, str]:
    """Executes a tool on the Remote Spanner MCP server via JSON-RPC 2.0."""
    if not mcp_url:
        return False, "No Spanner MCP URL provided"
        
    try:
        token = get_google_access_token()
        headers = {"content-type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"
            
        payload = {
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/call",
            "params": {
                "name": tool_name,
                "arguments": arguments
            }
        }
        
        response = httpx.post(mcp_url, json=payload, headers=headers, timeout=timeout)
        if response.status_code != 200:
            return False, f"Failed to connect to Spanner MCP (Status: {response.status_code}): {response.text}"
            
        res_json = response.json()
        if "error" in res_json:
            return False, f"Spanner MCP error: {res_json['error'].get('message', 'Unknown error')}"
            
        result = res_json.get("result", {})
        is_error = result.get("isError", False) or result.get("is_error", False)
        content = result.get("content", [])
        text_outputs = [item.get("text", "") for item in content if "text" in item]
        full_text = "\n".join(text_outputs)
        
        if is_error:
            return False, full_text or "Error executing MCP tool"
            
        return True, full_text or "Tool executed successfully"
        
    except Exception as e:
        return False, f"Google Spanner MCP execution error: {e}"

def clean_ddl_statements(ddl: str) -> list[str]:
    """Splits a DDL string into individual executable SQL statements, stripping comments and empty chunks."""
    raw = [s.strip() for s in ddl.split(";") if s.strip()]
    cleaned = []
    for stmt in raw:
        lines = []
        for line in stmt.splitlines():
            sline = line.strip()
            if sline.startswith("--") or sline.startswith("/*"):
                continue
            lines.append(line)
        body = "\n".join(lines).strip()
        if body:
            cleaned.append(body)
    return cleaned


def apply_ddl_on_spanner_rest(
    ddl: str,
    database_path: str,
    timeout: float = 300.0,
) -> tuple[bool, str]:
    """Applies DDL statements directly to Cloud Spanner database using Cloud Spanner REST API v1.
    If tables or property graphs already exist in the database, it filters out redundant CREATE statements
    and converts schema additions (such as newly added columns like ParentSiteId) into ALTER TABLE statements.
    """
    base_url, full_db, headers, target_err = _resolve_spanner_rest_target(database_path)
    if target_err:
        return False, target_err

    statements = clean_ddl_statements(ddl)
    if not statements:
        return True, "No DDL statements to apply"

    # Inspect existing database schema to filter out already-existing objects
    try:
        exists, existing_stmts, _ = get_database_ddl_on_spanner_rest(database_path, timeout=30.0)
    except Exception:
        exists, existing_stmts = False, []

    existing_table_names: set[str] = set()
    existing_columns_by_table: dict[str, set[str]] = {}
    existing_graphs: set[str] = set()

    if exists and existing_stmts:
        for stmt in existing_stmts:
            m_t = re.match(r"^\s*CREATE\s+TABLE\s+([A-Za-z0-9_]+)", stmt, re.IGNORECASE)
            if m_t:
                tbl = m_t.group(1)
                existing_table_names.add(tbl)
                # extract column names
                m_body = re.search(r"\((.*)\)\s*PRIMARY\s+KEY", stmt, re.IGNORECASE | re.DOTALL)
                if m_body:
                    cols = set()
                    for line in m_body.group(1).splitlines():
                        c_line = line.strip().rstrip(",")
                        if c_line and not c_line.upper().startswith("CONSTRAINT"):
                            c_name = c_line.split()[0]
                            cols.add(c_name)
                    existing_columns_by_table[tbl] = cols

            m_g = re.match(r"^\s*CREATE(?:\s+OR\s+REPLACE)?\s+PROPERTY\s+GRAPH\s+([A-Za-z0-9_]+)", stmt, re.IGNORECASE)
            if m_g:
                existing_graphs.add(m_g.group(1))

    # Filter or convert statements
    applicable_statements: list[str] = []
    for stmt in statements:
        m_t = re.match(r"^\s*CREATE\s+TABLE\s+([A-Za-z0-9_]+)", stmt, re.IGNORECASE)
        if m_t:
            tbl = m_t.group(1)
            if tbl in existing_table_names:
                # Table already exists; check if new columns need to be added via ALTER TABLE
                m_body = re.search(r"\((.*)\)\s*PRIMARY\s+KEY", stmt, re.IGNORECASE | re.DOTALL)
                if m_body and tbl in existing_columns_by_table:
                    for line in m_body.group(1).splitlines():
                        c_line = line.strip().rstrip(",")
                        if c_line and not c_line.upper().startswith("CONSTRAINT"):
                            parts = c_line.split(None, 1)
                            if len(parts) >= 2:
                                c_name, c_type = parts[0], parts[1]
                                if c_name not in existing_columns_by_table[tbl]:
                                    # Add missing column
                                    alter_stmt = f"ALTER TABLE {tbl} ADD COLUMN {c_name} {c_type}"
                                    applicable_statements.append(alter_stmt)
                continue
            applicable_statements.append(stmt)
            continue

        # Property graph: use CREATE OR REPLACE PROPERTY GRAPH when updating an existing graph
        m_g = re.match(r"^\s*CREATE(?:\s+OR\s+REPLACE)?\s+PROPERTY\s+GRAPH\s+([A-Za-z0-9_]+)", stmt, re.IGNORECASE)
        if m_g:
            g_name = m_g.group(1)
            if exists and g_name in existing_graphs and not re.match(r"^\s*CREATE\s+OR\s+REPLACE\s+PROPERTY\s+GRAPH", stmt, re.IGNORECASE):
                stmt = re.sub(r"^\s*CREATE\s+PROPERTY\s+GRAPH", "CREATE OR REPLACE PROPERTY GRAPH", stmt, flags=re.IGNORECASE)
            applicable_statements.append(stmt)
            continue

        applicable_statements.append(stmt)

    if not applicable_statements:
        return True, f"Schema is already up to date ({len(existing_table_names)} tables verified on Cloud Spanner)."

    try:
        with httpx.Client(headers=headers, timeout=60.0) as client:
            resp = None
            if not exists:
                parts = full_db.split("/")
                if len(parts) >= 6 and parts[0] == "projects" and parts[2] == "instances" and parts[4] == "databases":
                    parent_inst = "/".join(parts[:4])
                    db_id = parts[5]
                    create_url = f"{base_url}/v1/{parent_inst}/databases"
                    create_payload = {
                        "createStatement": f"CREATE DATABASE `{db_id}`",
                        "extraStatements": applicable_statements,
                    }
                    resp = client.post(create_url, json=create_payload)
                    if resp.status_code == 409:
                        # Database was concurrently created; fall through to PATCH /ddl
                        resp = None

            if resp is None:
                patch_url = f"{base_url}/v1/{full_db}/ddl"
                resp = client.patch(patch_url, json={"statements": applicable_statements})

            if resp.status_code not in (200, 201):
                try:
                    err_msg = resp.json().get("error", {}).get("message", resp.text)
                except Exception:
                    err_msg = resp.text
                return False, f"Cloud Spanner DDL request failed ({resp.status_code}): {err_msg}"

            op = resp.json()
            op_name = op.get("name")
            if not op_name:
                return True, f"Successfully submitted {len(applicable_statements)} DDL statements to Cloud Spanner ({full_db})"

            # Poll operation until done
            op_url = f"{base_url}/v1/{op_name}"
            start_time = time.time()
            poll_interval = 2.0
            while time.time() - start_time < timeout:
                time.sleep(poll_interval)
                op_resp = client.get(op_url)
                if op_resp.status_code == 200:
                    op_data = op_resp.json()
                    if op_data.get("done", False):
                        if "error" in op_data:
                            return False, f"Cloud Spanner DDL error: {op_data['error'].get('message', 'Unknown error')}"
                        return True, f"Successfully applied {len(applicable_statements)} DDL updates to Cloud Spanner ({full_db})"
                poll_interval = min(poll_interval * 1.5, 10.0)

            return False, f"Timeout ({timeout}s) waiting for Spanner DDL operation: {op_name}"
    except Exception as e:
        return False, f"Cloud Spanner DDL execution exception: {e}"


def get_database_ddl_on_spanner_rest(
    database_path: str,
    timeout: float = 30.0,
) -> tuple[bool, list[str], str]:
    """Retrieves current DDL statements from Cloud Spanner database using REST API v1.
    Returns (exists, statements, error_message).
    """
    base_url, full_db, headers, target_err = _resolve_spanner_rest_target(database_path)
    if target_err:
        return False, [], target_err

    get_url = f"{base_url}/v1/{full_db}/ddl"
    try:
        with httpx.Client(headers=headers, timeout=timeout) as client:
            resp = client.get(get_url)
            if resp.status_code == 200:
                statements = resp.json().get("statements", [])
                return True, statements, ""
            if resp.status_code == 404:
                return False, [], f"Database not found: {full_db}"
            try:
                err_msg = resp.json().get("error", {}).get("message", resp.text)
            except Exception:
                err_msg = resp.text
            return False, [], f"Spanner error ({resp.status_code}): {err_msg}"
    except Exception as e:
        return False, [], f"Spanner connection error: {e}"


def validate_ddl(
    ddl: str,
    mcp_url: str | None = DEFAULT_MCP_URL,
    mcp_tool: str | None = "update_database_schema",
    database: str | None = None,
    use_emulator: bool = False,
    emulator_host: str | None = None,
) -> tuple[bool, str | None]:
    """Validate Spanner DDL syntax using direct Spanner REST API, Google Spanner MCP server, or local Spanner Emulator."""
    if use_emulator or os.getenv("SPANNER_EMULATOR_HOST"):
        return validate_ddl_on_emulator(ddl, emulator_url=emulator_host, database_path=database)

    # If database is provided and target is Cloud Spanner REST
    if database and (not mcp_url or "spanner.googleapis.com" in mcp_url):
        return apply_ddl_on_spanner_rest(ddl, database_path=database)

    if not mcp_url:
        return False, "No Spanner MCP URL or database path provided"
        
    args = {}
    statements = clean_ddl_statements(ddl)
    target_tool_name = mcp_tool or "update_database_schema"
    
    if target_tool_name == "create_database":
        if not database:
            return False, "Database path is required for create_database tool (provide --database or set SPANNER_DATABASE)"
        parts = database.split("/")
        if len(parts) >= 6 and parts[0] == "projects" and parts[2] == "instances" and parts[4] == "databases":
            parent = "/".join(parts[:4])
            db_id = parts[5]
        else:
            return False, f"Invalid database path format: {database}. Expected projects/<project>/instances/<instance>/databases/<database_id>"
        
        args["parent"] = parent
        args["createStatement"] = f"CREATE DATABASE `{db_id}`"
        args["extraStatements"] = statements
    elif target_tool_name == "update_database_schema":
        if not database:
            return False, "Database path is required for update_database_schema tool (provide --database or set SPANNER_DATABASE)"
        args["database"] = database
        args["statements"] = statements
    else:
        args["ddl"] = ddl
        
    ok, msg = call_spanner_mcp_tool(mcp_url, target_tool_name, args, timeout=120.0)
    if not ok and database:
        # Fallback to direct Spanner REST API
        return apply_ddl_on_spanner_rest(ddl, database_path=database)
    return ok, msg

def check_database_existence(
    mcp_url: str | None = DEFAULT_MCP_URL,
    mcp_tool: str | None = None,
    database: str | None = None,
    use_emulator: bool = False,
    emulator_host: str | None = None,
) -> tuple[bool | None, str | None]:
    """Checks if the database exists via Spanner REST, Spanner MCP, or Spanner Emulator."""
    if use_emulator or os.getenv("SPANNER_EMULATOR_HOST"):
        db_ids, err = list_emulator_databases(emulator_url=emulator_host)
        if err:
            return None, err
        target_id = database.split("/")[-1] if database else ""
        return target_id in db_ids, None

    if database and (not mcp_url or "spanner.googleapis.com" in mcp_url):
        exists, _, err_msg = get_database_ddl_on_spanner_rest(database)
        if exists:
            return True, None
        if "not found" in err_msg.lower():
            return False, None
        return None, err_msg

    if not mcp_url:
        return None, "No remote MCP URL provided for database check"
        
    if not database:
        return None, "No database path provided"
        
    success, msg = call_spanner_mcp_tool(
        mcp_url=mcp_url,
        tool_name="get_database_ddl",
        arguments={"database": database},
        timeout=10.0
    )
    
    if success:
        return True, None
        
    msg_lower = msg.lower()
    if "not found" in msg_lower or "not_found" in msg_lower or "database not found" in msg_lower:
        return False, None
        
    return None, msg

def drop_spanner_database(
    project_id: str,
    instance_id: str,
    db_id: str,
    use_emulator: bool = False,
    emulator_host: str | None = None
) -> tuple[bool, str]:
    """Drops a Cloud Spanner database using REST API, with emulator and gcloud fallbacks."""
    if use_emulator or os.getenv("SPANNER_EMULATOR_HOST"):
        return drop_emulator_database(f"projects/{project_id}/instances/{instance_id}/databases/{db_id}", emulator_url=emulator_host)

    token = get_google_access_token()
    if token:
        url = f"https://spanner.googleapis.com/v1/projects/{project_id}/instances/{instance_id}/databases/{db_id}"
        headers = {
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json"
        }
        try:
            resp = httpx.delete(url, headers=headers, timeout=30.0)
            if resp.status_code in (200, 204):
                return True, "Database deleted successfully"
            elif resp.status_code == 404:
                return True, "Database already deleted or not found"
        except Exception:
            pass

    # Fallback to gcloud CLI
    import subprocess
    cmd = [
        "gcloud", "spanner", "databases", "delete", db_id,
        "--instance", instance_id,
        "--project", project_id,
        "--quiet"
    ]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode == 0:
        return True, "Database deleted successfully via gcloud"
    return False, (res.stderr or res.stdout or "Failed to delete database via gcloud").strip()

def list_spanner_databases(
    project_id: str,
    instance_id: str,
    use_emulator: bool = False,
    emulator_host: str | None = None
) -> tuple[list[str], str | None]:
    """Lists all database IDs in a Cloud Spanner instance using REST API / gcloud / emulator."""
    if use_emulator or os.getenv("SPANNER_EMULATOR_HOST"):
        return list_emulator_databases(emulator_url=emulator_host, project_id=project_id, instance_id=instance_id)

    token = get_google_access_token()
    if token:
        url = f"https://spanner.googleapis.com/v1/projects/{project_id}/instances/{instance_id}/databases"
        headers = {"Authorization": f"Bearer {token}"}
        try:
            resp = httpx.get(url, headers=headers, timeout=30.0)
            if resp.status_code == 200:
                data = resp.json()
                databases = data.get("databases", [])
                db_ids = [db["name"].split("/")[-1] for db in databases if "name" in db]
                return db_ids, None
        except Exception:
            pass

    # Fallback to gcloud CLI
    import subprocess
    import json
    cmd = [
        "gcloud", "spanner", "databases", "list",
        "--instance", instance_id,
        "--project", project_id,
        "--format=json"
    ]
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode == 0:
        try:
            data = json.loads(res.stdout)
            db_ids = [db["name"].split("/")[-1] for db in data if "name" in db]
            return db_ids, None
        except Exception:
            pass
    return [], (res.stderr or "Failed to list databases").strip()


def encode_spanner_rest_value(val):
    """Encodes a Python value into Cloud Spanner REST API v1 JSON ListValue representation."""
    import base64
    from datetime import date, datetime, timezone
    from decimal import Decimal

    if val is None:
        return None
    if isinstance(val, bool):
        return val
    if isinstance(val, int):
        # Cloud Spanner REST v1 requires INT64 encoded as a decimal string
        return str(val)
    if isinstance(val, Decimal):
        return format(val, "f")
    if isinstance(val, float):
        return val
    if isinstance(val, (bytes, bytearray)):
        return base64.b64encode(bytes(val)).decode("ascii")
    if isinstance(val, dict):
        return json.dumps(val, sort_keys=True)
    if isinstance(val, datetime):
        utc_dt = val.astimezone(timezone.utc) if val.tzinfo else val.replace(tzinfo=timezone.utc)
        return utc_dt.strftime("%Y-%m-%dT%H:%M:%SZ")
    if isinstance(val, date):
        return val.strftime("%Y-%m-%d")
    if isinstance(val, (list, tuple)):
        return [encode_spanner_rest_value(x) for x in val]
    return str(val)


class SpannerMutationClient:
    """Thread-safe Cloud Spanner / Emulator REST v1 client for atomic ACID mutations and queries.

    Maintains per-thread HTTP clients and Spanner sessions so a single instance can safely drive
    parallel worker pools (`--workers N`) with automatic ADC token refresh and ABORTED retry.
    """

    def __init__(
        self,
        database_path: str,
        use_emulator: bool = False,
        emulator_host: str | None = None,
        timeout: float = 120.0,
    ) -> None:
        import threading

        self.use_emulator = bool(use_emulator or os.getenv("SPANNER_EMULATOR_HOST"))
        self.timeout = timeout
        self._lock = threading.Lock()
        self._local = threading.local()
        self._all_sessions: list[tuple[httpx.Client, str]] = []

        if self.use_emulator:
            self.base_url = _normalize_emulator_url(emulator_host)
            proj, inst, db_id, full_db = _resolve_emulator_db_resource(database_path)
            self.project_id = proj
            self.instance_id = inst
            self.database_id = db_id
            self.instance_path = f"projects/{proj}/instances/{inst}"
            self.database_path = full_db
        else:
            cleaned = database_path.strip("/")
            parts = cleaned.split("/")
            if len(parts) != 6 or parts[0] != "projects" or parts[2] != "instances" or parts[4] != "databases":
                raise ValueError(
                    f"Invalid Cloud Spanner database path: {database_path!r}. "
                    "Expected projects/<PROJECT>/instances/<INSTANCE>/databases/<DATABASE>."
                )
            self.base_url = "https://spanner.googleapis.com"
            self.project_id = parts[1]
            self.instance_id = parts[3]
            self.database_id = parts[5]
            self.instance_path = f"projects/{self.project_id}/instances/{self.instance_id}"
            self.database_path = cleaned

    def _get_http(self) -> httpx.Client:
        client = getattr(self._local, "http", None)
        if client is None:
            client = httpx.Client(
                timeout=httpx.Timeout(connect=15.0, read=self.timeout, write=60.0, pool=15.0)
            )
            self._local.http = client
        return client

    def _reset_http(self) -> httpx.Client:
        old = getattr(self._local, "http", None)
        if old is not None:
            try:
                old.close()
            except Exception:
                pass
        self._local.http = None
        return self._get_http()

    def _headers(self, force_refresh: bool = False) -> dict[str, str]:
        if self.use_emulator:
            return {"Content-Type": "application/json"}
        with self._lock:
            token = get_google_access_token(force_refresh=force_refresh)
        if not token:
            raise RuntimeError(
                "Unable to retrieve Google Cloud access token. "
                "Run 'gcloud auth application-default login' or pass --emulator."
            )
        return {
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        }

    def _request(self, method: str, path: str, json_body: dict | None = None) -> dict:
        import random

        url = f"{self.base_url}/v1/{path.lstrip('/')}"
        refreshed = False
        max_attempts = 8
        last_exc: Exception | None = None
        for attempt in range(max_attempts):
            http = self._get_http()
            headers = self._headers(force_refresh=refreshed)
            try:
                resp = http.request(method, url, headers=headers, json=json_body)
            except (httpx.TransportError, httpx.TimeoutException, OSError) as exc:
                last_exc = exc
                self._reset_http()
                if attempt < max_attempts - 1:
                    time.sleep(min(20.0, 0.4 * (2 ** attempt)) * random.uniform(0.8, 1.2))
                    continue
                raise RuntimeError(f"Spanner REST {method} {path} transport failed after {max_attempts} attempts: {exc}") from exc

            if resp.status_code in (200, 201):
                return resp.json() if resp.text else {}
            if resp.status_code == 401 and not self.use_emulator and not refreshed:
                refreshed = True
                continue
            if resp.status_code in (429, 500, 502, 503, 504) and attempt < max_attempts - 1:
                time.sleep(min(20.0, 0.4 * (2 ** attempt)) * random.uniform(0.8, 1.2))
                continue
            try:
                msg = resp.json().get("error", {}).get("message") or resp.text
            except Exception:
                msg = resp.text
            raise RuntimeError(f"Spanner REST {method} {path} failed ({resp.status_code}): {msg}")
        raise RuntimeError(f"Spanner REST {method} {path} exhausted retries: {last_exc}")

    def close(self) -> None:
        with self._lock:
            items = list(self._all_sessions)
            self._all_sessions.clear()
        seen_clients: set[int] = set()
        for http, sess in items:
            try:
                http.delete(f"{self.base_url}/v1/{sess}", headers=self._headers())
            except Exception:
                pass
            if id(http) not in seen_clients:
                seen_clients.add(id(http))
                try:
                    http.close()
                except Exception:
                    pass

    def ensure_session(self) -> str:
        sess = getattr(self._local, "session", None)
        if not sess:
            res = self._request("POST", f"{self.database_path}/sessions", {})
            sess = res["name"]
            self._local.session = sess
            with self._lock:
                self._all_sessions.append((self._get_http(), sess))
        return sess

    def _reset_session(self) -> str:
        self._local.session = None
        return self.ensure_session()

    def database_exists(self) -> bool:
        if self.use_emulator:
            inst_url = f"{self.base_url}/v1/{self.instance_path}"
            http = self._get_http()
            if http.get(inst_url, headers=self._headers()).status_code != 200:
                http.post(
                    f"{self.base_url}/v1/projects/{self.project_id}/instances",
                    headers=self._headers(),
                    json={
                        "instanceId": self.instance_id,
                        "instance": {
                            "config": f"projects/{self.project_id}/instanceConfigs/emulator-config",
                            "displayName": self.instance_id,
                            "nodeCount": 1,
                        },
                    },
                )
        try:
            self._request("GET", self.database_path)
            return True
        except RuntimeError as exc:
            msg = str(exc).upper()
            if "(404)" in msg or "NOT_FOUND" in msg or "NOT FOUND" in msg:
                return False
            raise

    def _wait_lro(self, op_name: str, label: str = "DDL operation", max_wait_sec: float = 900.0) -> None:
        deadline = time.monotonic() + max_wait_sec
        while True:
            op = self._request("GET", op_name)
            if op.get("done"):
                if "error" in op:
                    raise RuntimeError(f"{label} failed: {op['error'].get('message', op['error'])}")
                return
            if time.monotonic() >= deadline:
                raise RuntimeError(f"{label} timed out after {int(max_wait_sec)}s (operation: {op_name})")
            time.sleep(1.5)

    def create_database(self, ddl_statements: list[str]) -> None:
        body = {
            "createStatement": f"CREATE DATABASE `{self.database_id}`",
            "extraStatements": ddl_statements,
        }
        op = self._request("POST", f"{self.instance_path}/databases", body)
        if op.get("name"):
            self._wait_lro(op["name"], label=f"Create database {self.database_id}")

    def update_ddl(self, ddl_statements: list[str]) -> None:
        op = self._request("PATCH", f"{self.database_path}/ddl", {"statements": ddl_statements})
        if op.get("name"):
            self._wait_lro(op["name"], label=f"Update DDL on {self.database_id}")

    def query(self, sql: str) -> list[dict]:
        sess = self.ensure_session()
        for attempt in range(3):
            try:
                res = self._request(
                    "POST",
                    f"{sess}:executeSql",
                    {"transaction": {"singleUse": {"readOnly": {"strong": True}}}, "sql": sql},
                )
                fields = [f["name"] for f in res.get("metadata", {}).get("rowType", {}).get("fields", [])]
                return [dict(zip(fields, row)) for row in res.get("rows", [])]
            except Exception as exc:
                if "SESSION NOT FOUND" in str(exc).upper() and attempt < 2:
                    sess = self._reset_session()
                    continue
                raise
        return []

    def execute_batch_dml(self, statements: list[str], chunk_size: int = 10) -> int:
        if not statements:
            return 0
        sess = self.ensure_session()
        total = 0
        for start in range(0, len(statements), chunk_size):
            chunk = statements[start : start + chunk_size]
            for attempt in range(5):
                tx = self._request("POST", f"{sess}:beginTransaction", {"options": {"readWrite": {}}})
                tx_id = tx["id"]
                try:
                    batch_resp = self._request(
                        "POST",
                        f"{sess}:executeBatchDml",
                        {
                            "transaction": {"id": tx_id},
                            "statements": [{"sql": s} for s in chunk],
                            "seqno": 1,
                        },
                    )
                    status = batch_resp.get("status", {})
                    if status.get("code", 0) != 0:
                        raise RuntimeError(f"BatchDML error: {status.get('message', status)}")
                    self._request("POST", f"{sess}:commit", {"transactionId": tx_id})
                    total += len(chunk)
                    break
                except Exception as exc:
                    try:
                        self._request("POST", f"{sess}:rollback", {"transactionId": tx_id})
                    except Exception:
                        pass
                    err_u = str(exc).upper()
                    if ("ABORTED" in err_u or "SESSION NOT FOUND" in err_u) and attempt < 4:
                        if "SESSION NOT FOUND" in err_u:
                            sess = self._reset_session()
                        time.sleep(0.3 * (2 ** attempt))
                        continue
                    raise
        return total

    def commit_mutations_atomic(self, table_batches: list[tuple[str, list[str], list[list]]]) -> int:
        """Commits ALL table mutations in ONE atomic singleUseTransaction readWrite RPC (zero orphans)."""
        mutations: list[dict] = []
        total_rows = 0
        for table_name, columns, rows in table_batches:
            if not rows:
                continue
            encoded_rows = [[encode_spanner_rest_value(v) for v in row] for row in rows]
            mutations.append(
                {
                    "insertOrUpdate": {
                        "table": table_name,
                        "columns": columns,
                        "values": encoded_rows,
                    }
                }
            )
            total_rows += len(rows)

        if not mutations:
            return 0

        import random

        sess = self.ensure_session()
        payload = {
            "singleUseTransaction": {"readWrite": {}},
            "mutations": mutations,
        }
        max_attempts = 8
        for attempt in range(max_attempts):
            try:
                self._request("POST", f"{sess}:commit", payload)
                return total_rows
            except Exception as exc:
                msg = str(exc).upper()
                if (
                    any(k in msg for k in ("ABORTED", "SESSION NOT FOUND", "DEADLINE_EXCEEDED", "UNAVAILABLE"))
                    and attempt < max_attempts - 1
                ):
                    if "SESSION NOT FOUND" in msg:
                        sess = self._reset_session()
                    time.sleep(min(15.0, 0.25 * (2 ** attempt)) * random.uniform(0.75, 1.25))
                    continue
                raise
        raise RuntimeError("Atomic commit exhausted retries")


