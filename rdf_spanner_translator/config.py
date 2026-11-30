import os

# =============================================================================
# CENTRALIZED CONFIGURATION FOR RDF-TO-SPANNER TRANSLATOR
# =============================================================================

# Default Gemini model used across translation, self-correction, semantic audit, and query verification.
# Can be overridden via GEMINI_MODEL environment variable or CLI --model parameter.
DEFAULT_GEMINI_MODEL: str = os.getenv("GEMINI_MODEL", "gemini-4-hydrogen")

# Default fallback Gemini model used automatically if the primary model encounters transient capacity errors (503/429).
FALLBACK_GEMINI_MODEL: str = os.getenv("GEMINI_FALLBACK_MODEL", "gemini-3.8-flash")

# Default thinking level for Gemini 4/3 models (low, medium, high, xhigh).
DEFAULT_THINKING_LEVEL: str = os.getenv("GEMINI_THINKING_LEVEL", "low")

# Default Remote Spanner MCP Server URL
DEFAULT_MCP_URL: str = os.getenv("SPANNER_REMOTE_MCP_URL", "https://spanner.googleapis.com/mcp")

# Default Local Cloud Spanner Emulator Configuration (REST API port 9020)
DEFAULT_EMULATOR_HOST: str = os.getenv("SPANNER_EMULATOR_HOST", "http://localhost:9020")
DEFAULT_EMULATOR_PROJECT: str = os.getenv("SPANNER_EMULATOR_PROJECT", "test-project")
DEFAULT_EMULATOR_INSTANCE: str = os.getenv("SPANNER_EMULATOR_INSTANCE", "test-instance")
