"""Synthetic read topics for the suite. Only explicitly mapped GET tools can run."""
from functools import lru_cache
import hashlib
import json
import re

from app.ai_operator.local_features import features, fit_rows
from app.ai_operator.local_tensorflow import finite, forward, vector

# Each topic has several noun phrases, independent of the evaluation commands.
TOPICS = {
    'FAM': {
        'ledgers': 'ledgers|general ledger|ledger accounts|ledger names|ledger register',
        'cost_centers': 'cost centers|cost centres|cost center list|accounting cost centres|cost center codes',
        'vouchers': 'vouchers|journal vouchers|voucher register|accounting vouchers|voucher entries',
        'voucher_types': 'voucher types|voucher categories|types of vouchers|voucher classes|voucher kinds',
        'financial_years': 'financial years|fiscal years|financial year options|accounting years|fiscal year list',
        'branches': 'branches|accounting branches|branch names|branch list|finance branches',
        'dashboard': 'finance dashboard|accounting overview|finance totals|accounts dashboard|accounting summary',
    },
    'Inventory': {
        'items': 'inventory items|stock items|product catalog|item list|inventory register|stock list|products|inventory',
        'dashboard': 'inventory dashboard|stock overview|inventory totals|stock summary|inventory overview|stock dashboard',
    },
    'Power Apps': {'forms':'forms|form templates|published forms','apps':'applications|custom apps|installed apps','connections':'connections|integrations|connected services'},
    'AI': {'agents':'agents|assistants|agent list','training':'training runs|trained models|training history','usage':'usage|token consumption|provider costs'},
    'Portals': {'customers':'customer portal|customer access|client accounts','vendors':'vendor portal|supplier access|vendor accounts','invites':'invitations|pending invites|portal invitations'},
    'Communication': {'messages':'messages|inbox|conversations','templates':'templates|message templates|email templates','delivery':'delivery logs|delivery status|failed deliveries'},
    'Admin Security': {'roles':'roles|permissions|access grants','sessions':'sessions|active logins|signed in users','audit':'audit trail|audit logs|security events'},
    'Analytics': {'reports':'reports|saved reports|report library','dashboards':'dashboards|charts|visualizations','metrics':'metrics|indicators|kpis'},
    'Automation': {'workflows':'workflows|automation rules|flows','runs':'run history|execution logs|failed runs','triggers':'triggers|event listeners|scheduled triggers'},
    'Business OS': {'modules':'modules|enabled modules|installed modules','dependencies':'dependencies|module dependencies|requirements','plans':'plans|packages|subscriptions'},
    'Customization': {'fields':'custom fields|field definitions|fields','layouts':'layouts|page designs|screen layouts','themes':'themes|branding|colors'},
    'Industry Packs': {'catalog':'catalog|available packs|industry templates','installed':'installed packs|enabled packs|active packs','versions':'versions|updates|release history'},
    'Interns Hub': {'interns':'interns|trainees|intern directory','assignments':'assignments|intern tasks|projects','certificates':'certificates|completion letters|credentials'},
    'SaaS': {'tenants':'tenants|organizations|tenant list','subscriptions':'subscriptions|pricing plans|billing plans','usage':'usage|consumption|quotas'},
    'Scheduling': {'appointments':'appointments|meetings|bookings','availability':'availability|open slots|free time','calendars':'calendars|calendar settings|calendar list'},
}

TOOLS = {
    'FAM': {name: 'fam.' + name for name in TOPICS['FAM']},
    'Inventory': {'items': 'srm.inventory', 'dashboard': 'srm.dashboard'},
}


@lru_cache(maxsize=1)
def dataset():
    rows = [{'module': module, 'intent': label, 'text': prefix + phrase}
            for module, topics in TOPICS.items() for label, terms in topics.items()
            for phrase in terms.split('|')
            for prefix in ('Show ', 'Review current ', 'Open my ', 'I need the ', 'Fetch available ')]
    idf, vectors = fit_rows(rows)
    return rows, idf, vectors


def fingerprint():
    return hashlib.sha256(json.dumps(dataset()[0], sort_keys=True).encode()).hexdigest()


@lru_cache(maxsize=2)
def read(path, stamp, size):
    if size > 10_000_000:
        raise ValueError('Oversized module models')
    data = json.loads(path.read_text(encoding='utf-8'))
    vocab = dataset()[1]
    if (data['corpus'] != fingerprint() or data['vocabulary'] != sorted(vocab)
            or data['idf'] != [vocab[w] for w in sorted(vocab)] or set(data['models']) != set(TOPICS)):
        raise ValueError('Incompatible module corpus')
    for module, model in data['models'].items():
        labels = sorted(TOPICS[module])
        if model['labels'] != labels:
            raise ValueError('Invalid topic labels')
        for key, count, width in [('w1', len(vocab), 24), ('w2', 24, len(labels))]:
            if len(model[key]) != count or any(len(row) != width or not finite(row) for row in model[key]):
                raise ValueError('Invalid module weights')
        for key, count in [('b1', 24), ('b2', len(labels))]:
            if len(model[key]) != count or not finite(model[key]):
                raise ValueError('Invalid module bias')
    return data


def load():
    from app.ai_operator.local_tensorflow import base_directory
    path = base_directory() / 'topics.json'
    try:
        stat = path.stat()
        return read(path, stat.st_mtime_ns, stat.st_size)
    except (OSError, ValueError, TypeError, KeyError, OverflowError):
        return None


def predict(module, text):
    data = load()
    if not data:
        return None
    model = data['models'][module]
    values = forward(vector(text, data), model)
    first, second = sorted(range(len(values)), key=values.__getitem__, reverse=True)[:2]
    label = model['labels'][first]
    words = set(features(text))
    matches = {key for key, phrases in TOPICS[module].items()
               if any(set(features(term)) <= words for term in phrases.split('|'))}
    # Require a matching topic plus a read request. Never infer write authority.
    read_only = re.match(r'^(?:please\s+)?(?:show|list|view|display|fetch|open|review|get|find|give|what|which|can i see|could you show)\b', text.strip(), re.I)
    unsafe = re.search(r"\b(?:not|never|don['’]?t|delete|create|add|change|edit|update|post|pay|send|transfer|remove|cancel|approve|adjust|issue|export)\b", text, re.I)
    # The mapped endpoints return unfiltered samples. Decline qualifiers that
    # cannot be expressed in that contract instead of silently dropping them.
    if module in TOOLS:
        allowed = set('i see view review open fetch current currently configured here registered recent latest file available names now'.split())
        for term in TOPICS[module][label].split('|'):
            allowed.update(features(term))
        if any(' ' not in token and token not in allowed for token in words):
            return dict(engine='tensorflow-module-topics-v1', intent=label, score=values[first],
                        accepted=False, used=False, tensorflow_version=data['tensorflow_version'])
    compound = re.search(r'\b(?:and|also|or)\b|[;:]', text, re.I)
    accepted = bool(read_only and not unsafe and not compound and label in matches and values[first] >= .80
                    and values[first] - values[second] >= .25)
    return {'engine': 'tensorflow-module-topics-v1', 'intent': label, 'score': values[first],
            'accepted': accepted, 'used': False, 'tensorflow_version': data['tensorflow_version']}
