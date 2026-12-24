# Offline module models

The local server reads numeric TensorFlow exports from `LOCAL_NLP_MODEL_DIR`, defaulting to `.local/local-tensorflow-v1` in the checkout. The weights and evaluation files are private, ignored local files. A new checkout needs a verified copy or a fresh training run. Platform and company releases retain precedence for the original four modules. The separate PMS command router remains unchanged.

## Application coverage

In the Suite Operator, choose Local and open the Local command library.

| Scope | Training examples | Behavior |
| --- | ---: | --- |
| CRM, PMS, HRMS | 1,200 each | Existing intent, slot and review flows |
| Sales / SRM | 698 | Existing sales reads and handoffs |
| FAM | 175 | Authorized reads of ledgers, cost centers, vouchers, voucher types, branches, financial years and dashboard |
| Inventory | 70 | Authorized SRM item list and dashboard reads |
| 13 other areas | 45 each | Preview a topic without reading records or executing actions |
| Shared dialogue model | 4,164 turns | Follow-up interpretation with existing validation and review |

Preview covers Power Apps, AI, Portals, Communication, Admin Security, Analytics, Automation, Business OS, Customization, Industry Packs, Interns Hub, SaaS and Scheduling. Select a module and use **Preview topic**. No new tools are granted. Finance and Inventory examples use the explicit prefixes `FAM:` and `Inventory:`. These reads return bounded samples. They do not promise complete reports or support arbitrary filters.

## Reproduce a local candidate

Run from the backend directory using Python with `requirements-local-nlp.txt` in a separate training environment. Choose an unused folder outside public assets.

```powershell
$candidate = "../.local/new-offline-candidate"
python scripts/train_tensorflow_local_nlp.py --expanded --output $candidate
python scripts/train_action_dialogue.py --output $candidate
python scripts/train_module_topics.py --output $candidate
```

Switch to the backend application environment for evaluation.

```powershell
$env:LOCAL_NLP_MODEL_DIR = (Resolve-Path $candidate).Path
$env:ACTION_DIALOGUE_TEST_MODEL_DIR = $env:LOCAL_NLP_MODEL_DIR
$env:TEST_OFFLINE_MODULES = "1"
$env:LOCAL_NLP_REQUIRE_MODEL = "1"
python scripts/check_offline_modules.py
python scripts/benchmark_unseen_dialogue.py --model-dir $candidate
python scripts/benchmark_action_dialogue.py --model-dir $candidate
python -m pytest tests/test_offline_module_models.py tests/test_local_tensorflow.py tests/test_local_nlp_model.py tests/test_local_nlp_workflows.py tests/test_dialogue_encoder.py
```

The check script assumes no overriding platform release. It compares each normalized numeric input to training inputs for the same module. Read the detailed results before selecting a local candidate. Production releases use the existing platform approval and signing workflow.

## Local evaluation

The synthetic command check covered 66 phrasings. Of 40 with unseen numeric inputs, 39 matched the expected raw intent and 39 matched after application routing. PMS rules corrected a blocked-task classification. Sales declined a request for unpaid invoices this week. All 26 phrasings with familiar inputs matched. Some modules had only one unseen input. The separate pre-existing 40-command development set scored 30 raw and 39 routed. Frozen dialogue probes scored 103 of 120. These checks do not estimate production accuracy.

The model directory includes `command-check.json`, `evaluation.json`, `topics-evaluation.json`, `dialogue-evaluation.json`, `unseen-dialogue-evaluation.json` and `conversation-evaluation.json`. No customer records were used for training.
