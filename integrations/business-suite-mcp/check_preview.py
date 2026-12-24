import asyncio
from pathlib import Path
import runpy
import sys

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

from server import catalog, policies


async def check():
    here = Path(__file__).resolve().parent
    source = runpy.run_path(str(here.parents[1] / "backend/app/ai_agents/security_catalog.py"))
    expected = {(group, key) for group in ("LEGACY", "SUITE", "ASSISTANT", "ACTIONS")
                for key in source[group]}
    actual = [(row["source"], key) for row in catalog for key in row["features"]]
    assert set(actual) == expected and len(actual) == len(expected)
    for row in catalog:
        assert row["policy"] in policies
        if row["policy"] == "pilot":
            assert row["source"] == "SUITE"
            assert all(source["SUITE"][key][1] == "GET" for key in row["features"])

    params = StdioServerParameters(command=sys.executable, args=[str(here / "server.py")])
    async with stdio_client(params) as streams, ClientSession(*streams) as client:
        await client.initialize()
        assert [t.name for t in (await client.list_tools()).tools] == ["list_suite_features"]
        result = await client.call_tool("list_suite_features", {})
        assert result.structuredContent["count"] == len(expected)
        pilot = await client.call_tool("list_suite_features", {"area": "hrms", "policy": "pilot"})
        assert pilot.structuredContent["count"] == 5
        assert (await client.call_tool("hrms.approve_leave", {})).isError
        assert (await client.call_tool("list_suite_features", {"area": "unknown"})).isError
    print("Verified catalog coverage and MCP preview")


if __name__ == "__main__":
    asyncio.run(check())
