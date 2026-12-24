"""Evaluate saved local classifiers on fixed synthetic commands, without executing tools."""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app.ai_operator import local_tensorflow as tf, module_intents as topics
from app.ai_operator.local_nlp import parse, contexts

PROBES = {
    'CRM': {'leads.list':'Bring me the latest lead directory please', 'tasks.overdue':'Which customer follow ups are still past due now?', 'contacts.list':'Show current business contacts for my team', 'deals.list':'Display our active opportunity pipeline now'},
    'PMS': {'projects.list':'Show projects currently visible to my team', 'tasks.blocked':'List project tasks that remain blocked now', 'tasks.today':'Show project tasks falling due today please', 'tasks.overdue':'Which project tasks have slipped past their deadline?'},
    'HRMS': {'leave.balance':'Show my remaining leave balance this quarter', 'directory':'List our employee directory today', 'leave.pending':'Which leave applications still need approval?', 'policies':'Find current company policies for me'},
    'Sales': {'invoices.unpaid':'List the invoices still awaiting payment this week', 'orders.list':'Show current sales orders from customers', 'invoices.overdue':'Which invoices have gone past due now?', 'invoices.draft':'Display the invoices still in draft status'},
    'FAM': {'ledgers':'Show our current general ledger names please', 'cost_centers':'List the cost centres currently on file', 'vouchers':'Display recent journal vouchers please', 'voucher_types':'Which voucher types are configured here?', 'financial_years':'Show the fiscal years currently configured', 'branches':'Get our registered accounting branches', 'dashboard':'Open the latest finance dashboard please'},
    'Inventory': {'items':'List the stock items currently on file', 'dashboard':'Show the latest inventory totals please'},
    'Power Apps': {'forms':'List saved form templates here', 'connections':'Display existing connected services'},
    'AI': {'agents':'Show our configured assistants', 'training':'List recent training runs here'},
    'Portals': {'invites':'Show outstanding portal invitations', 'vendors':'Display vendor accounts currently registered'},
    'Communication': {'messages':'Review recent inbox messages', 'delivery':'Show failed deliveries from yesterday'},
    'Admin Security': {'roles':'List assigned access grants', 'sessions':'Display active logins right now'},
    'Analytics': {'reports':'Show recent saved reports', 'metrics':'List performance indicators here'},
    'Automation': {'runs':'Show previous execution logs', 'triggers':'List configured event listeners'},
    'Business OS': {'modules':'Which enabled modules are available today?', 'dependencies':'List current module dependencies here'},
    'Customization': {'fields':'Show newly added custom fields', 'themes':'Review saved branding options'},
    'Industry Packs': {'catalog':'Show available packs today', 'versions':'List recent release history'},
    'Interns Hub': {'interns':'Show our active trainees', 'certificates':'List issued completion letters'},
    'SaaS': {'tenants':'Show registered organizations', 'usage':'Review monthly consumption figures'},
    'Scheduling': {'appointments':'Show upcoming bookings', 'availability':'Find remaining open slots today'},
}


EXTRA = {
    'FAM': ('cost_centers', 'Can I see the available cost center codes?'),
    'Inventory': ('items', 'Display available products in our inventory'),
    'Power Apps': ('apps', 'Find current installed applications'),
    'AI': ('usage', 'Can I see token usage by provider?'),
    'Portals': ('customers', 'Get customer access for the client portal'),
    'Communication': ('templates', 'Which templates are available for email?'),
    'Admin Security': ('audit', 'Can I see the audit trail for security events?'),
    'Analytics': ('dashboards', 'Open the dashboards with charts'),
    'Automation': ('workflows', 'Which workflows have automation rules?'),
    'Business OS': ('plans', 'Can I see our subscription plans with packages?'),
    'Customization': ('layouts', 'Can I see screen layouts for pages?'),
    'Industry Packs': ('installed', 'List installed packs currently active'),
    'Interns Hub': ('assignments', 'Show intern projects with assignments'),
    'SaaS': ('subscriptions', 'Display subscriptions by billing plan'),
    'Scheduling': ('calendars', 'Can I see the calendar list?'),
}


def main():
    assert set(PROBES) == set(tf.FAMILIES) | set(topics.TOPICS)
    core, supplemental = tf.load(), topics.load()
    assert core and supplemental
    rows = json.loads(tf.artifact_path().with_name('commands.json').read_text(encoding='utf-8')) + topics.dataset()[0]
    def signature(module, text):
        data = supplemental if module in topics.TOPICS else core
        return module, tuple((index, round(weight, 8)) for index, weight in sorted(tf.vector(text, data).items()))
    seen = {signature(r['module'], r['text']) for r in rows}
    results = []
    for module, cases in PROBES.items():
        probes = list(cases.items())
        if module in EXTRA:
            probes.append(EXTRA[module])
        for expected, text in probes:
            novel = signature(module, text) not in seen
            if (expected, text) == EXTRA.get(module):
                assert novel, text
            if module in topics.TOPICS:
                prediction = topics.predict(module, text)
                routed = prediction['intent'] if prediction['accepted'] else None
                if module in topics.TOOLS:
                    if routed:
                        result = parse(module + ': ' + text)
                        tools = contexts(result)
                        routed = result.neural.get('intent') if tools and tools[0]['tool'] == topics.TOOLS[module][expected] else None
            else:
                assert expected in tf.FAMILIES[module], expected
                prediction = tf.predict(text, module)
                routed = parse(module + ': ' + text).intent
            results.append(dict(module=module, command=text, expected=expected, novel_vector=novel,
                                raw=prediction['intent'] if prediction else None, routed=routed))
    report = {}
    for novel, name in [(True,'unseen_inputs'), (False,'familiar_inputs')]:
        subset = [r for r in results if r['novel_vector'] == novel]
        report[name] = dict(total=len(subset), **{key:sum(r[key] == r['expected'] for r in subset)
                                                  for key in ('raw','routed')})
    assert {r['module'] for r in results if r['novel_vector']} == set(PROBES)
    print(json.dumps(dict(**report, results=results), indent=2))


if __name__ == '__main__':
    main()
