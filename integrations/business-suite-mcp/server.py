"""Local design preview. Never import the Suite backend or dispatch catalog names."""
import json
from pathlib import Path
from typing import Any, Literal

from mcp.server.fastmcp import FastMCP
from mcp.types import ToolAnnotations

server = FastMCP("Business Suite feature preview", host="127.0.0.1", port=8765,
                 stateless_http=True, json_response=True)
catalog = json.loads(Path(__file__).with_name("catalog.json").read_text())
policies = {
    "pilot": "Proposed first reads with limited fields and record access.",
    "restricted": "Requires separate review and narrower consent before read access.",
    "proposal": "Propose only. Review and execute inside Business Suite.",
    "suite_only": "Excluded from the proposed external interface.",
}


@server.tool(annotations=ToolAnnotations(readOnlyHint=True, destructiveHint=False,
                                         openWorldHint=False, idempotentHint=True))
def list_suite_features(
    area: Literal["all", "crm", "pms", "hrms", "srm", "fam", "cross",
                  "assistant", "actions"] = "all",
    policy: Literal["all", "pilot", "restricted", "proposal", "suite_only"] = "all",
) -> dict[str, Any]:
    """Browse proposed integrations by area and policy. No live data or callable actions."""
    rows = [row for row in catalog if area in ("all", row["area"])
            and policy in ("all", row["policy"])]
    return {"mode": "catalog_only", "policies": policies,
            "count": sum(len(row["features"]) for row in rows), "groups": rows}


if __name__ == "__main__":
    import argparse

    parser = argparse.ArgumentParser()
    parser.add_argument("--http", action="store_true", help="Serve on loopback only")
    server.run(transport="streamable-http" if parser.parse_args().http else "stdio")
