"""Opt-in checks against the locally installed numeric release."""
import os
import pytest

from app.ai_operator import module_intents, local_tensorflow
from tests.test_local_nlp_workflows import ROOT, command
from tests.test_suite_operator import setup_suite

pytestmark = pytest.mark.skipif(os.getenv('TEST_OFFLINE_MODULES') != '1', reason='requires trained offline models')


def test_installed_modules(client, db, monkeypatch):
    headers, *_ = setup_suite(client, db)
    def forbidden(*args, **kwargs):
        pytest.fail('Unexpected cloud call')
    monkeypatch.setattr('app.ai_operator.suite.generate_json', forbidden)
    assert local_tensorflow.status()['active']
    assert local_tensorflow.status()['dialogue_model']['active']
    catalog = client.get(ROOT+'/local-model', headers=headers, params={'module':'FAM'}).json()
    assert set(catalog['topic_modules']) == set(module_intents.TOPICS)
    assert catalog['examples']
    for module, topics in module_intents.TOPICS.items():
        label = next(iter(topics))
        text = 'Please list the latest ' + topics[label].split('|')[0]
        response = client.post(ROOT+'/local-topic', headers=headers, json=dict(module=module, text=text))
        assert response.json() == dict(intent=label, cloud_calls=0), (module, response.text)
    for text, tool in [('FAM: Show our current general ledger names please', 'fam.ledgers'),
                       ('Inventory: List the stock items currently on file', 'srm.inventory')]:
        run = command(client, headers, text)
        assert run['status'] == 'answered' and not run['plan']['steps'], run
        detail = run['result']['local_nlp']
        assert detail['intent'] == tool and detail['neural_prediction']['used']
        assert detail['cloud_calls'] == 0


@pytest.mark.parametrize('module,text', [
    ('FAM','Post all journal vouchers'), ('FAM','Do not show ledgers'),
    ('Inventory','Delete inventory items'), ('Inventory','Show inventory and adjust stock'),
    ('Scheduling','Show payroll bank transfers'),
    ('FAM','Show cancelled vouchers'), ('FAM','List vouchers for yesterday'),
    ('Inventory','Show stock from Warehouse West'),
])
def test_declines(module,text):
    assert not module_intents.predict(module,text)['accepted']
