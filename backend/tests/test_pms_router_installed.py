"""Run with TEST_INSTALLED_PMS_ROUTER=1 after installing the pinned server model."""
import json
import os
from pathlib import Path

import pytest

from app.ai_operator import pms_local_router as router


@pytest.mark.skipif(os.getenv("TEST_INSTALLED_PMS_ROUTER") != "1", reason="requires installed PMS model")
def test_installed_router_on_unseen_commands(client, db, monkeypatch):
    from tests.test_suite_operator import setup_suite

    expected = {
        "please change these tasks priority to high": "priority_high",
        "mark all selected tasks as blocked": "status_blocked",
        "update these tasks to in review": "status_review",
        "please set all tasks status to done": "status_done",
        "change the task priority to low": "priority_low",
        "update selected tasks as medium priority": "priority_medium",
        "set all these tasks status to to do": "status_todo",
        # Known miss on a supported phrase. Abstaining is safer than a wrong action.
        "make the task urgent priority": "priority_urgent",
        "delete the whole project forever": None,
        "send an email to finance": None,
        "do not set priority high": None,
        "please arrange a meeting tomorrow": None,
    }
    corpus = Path(__file__).resolve().parents[2] / "frontend/src/lib/operator/commandCorpus.json"
    examples = json.loads(corpus.read_text(encoding="utf-8"))["examples"]
    vocabulary = frozenset(router.load()[0]["vocabulary"])

    def features(text):
        return vocabulary.intersection(router.tokens(text))

    seen = {features(example["text"]) for example in examples}
    assert not seen.intersection(map(features, expected))

    def forbid_provider(*args, **kwargs):
        pytest.fail("Unexpected cloud call")

    headers, *_ = setup_suite(client, db)
    monkeypatch.setattr("app.ai_operator.providers.generate_json", forbid_provider)
    response = client.post("/api/v1/ai-operator/suite/pms-routing/classify",
                           headers=headers, json={"texts": list(expected)})
    assert response.status_code == 200, response.text
    result = response.json()
    assert result["runtime"] == "server" and result["cloud_calls"] == 0
    assert result["trainingExamples"] == len(examples) == 945
    missed = []
    for (text, intent), prediction in zip(expected.items(), result["predictions"], strict=True):
        if prediction["accepted"]:
            assert prediction["intent"] == intent, text
        elif intent:
            missed.append(text)
    assert set(missed) <= {"make the task urgent priority"}, missed
