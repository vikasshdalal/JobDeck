const el = id => document.getElementById(id);
const api = createLocalApi();
// The two dashboards use fixed loopback ports. Routing is enforced in the worker.
const primary = location.port === '8768';
const localValue = date => new Date(date - date.getTimezoneOffset() * 60000).toISOString().slice(0, 16);
const iso = id => el(id).value ? new Date(el(id).value).toISOString() : null;
let revision, defaultGreeting, previewTimer, previewRequest = 0, savedEnabled;
let directPreview = '';

function greetingData() {
  return {
    greeting: el('greeting').value,
    include_availability: el('include-availability').checked,
    text: el('wording').value,
    end: iso('ends')
  };
}

function fields() {
  const enabled = el('enabled').checked;
  const everyone = el('everyone').checked;
  el('starts').required = el('ends').required = enabled;
  el('wording').required = enabled && !everyone;
  el('wording-label').textContent = everyone ? 'Away message for availability (optional)' : 'Away message';
  el('audience').disabled = el('audience').hidden = everyone;
  el('availability-help').hidden = el('sassy-info').hidden = !everyone;
  el('edit-full').hidden = !el('include-availability').checked;
  el('greeting-hint').textContent = el('include-availability').checked
    ? 'The preview updates with your away message and end time.'
    : primary ? 'The greeting stays as written when your dates change.'
              : 'The greeting stays as written when your dates change. Sassy can still answer availability questions.';
}

function preview(delay = 160) {
  const request = ++previewRequest;
  clearTimeout(previewTimer);
  directPreview = '';
  el('edit-full').disabled = true;
  if (!el('everyone').checked) return;
  el('group-note').hidden = true;
  el('public-note').textContent = 'Updating preview…';
  previewTimer = setTimeout(async () => {
    try {
      const result = await api('/api/control/preview_away', greetingData());
      if (request !== previewRequest) return;
      directPreview = result.direct;
      el('public-note').textContent = directPreview;
      el('group-note').hidden = result.group === directPreview;
      el('group-note').textContent = 'In groups · ' + result.group;
      el('edit-full').disabled = false;
    } catch (error) {
      if (request === previewRequest) el('public-note').textContent = error.message;
    }
  }, delay);
}

function changed() {
  el('result').textContent = '';
  fields();
  preview();
}

async function load() {
  const data = await api('/api/away');
  const rule = data.rule;
  revision = rule.revision;
  defaultGreeting = data.default_greeting;
  savedEnabled = rule.enabled;
  if (primary) {
    el('reply-behavior').textContent = 'Each chat gets one away notice per absence. In chats with automation enabled, normal replies resume with the next incoming message. Other senders get only the notice. Groups still need to address Sassy. Pauses, opt-outs and limits still apply.';
    el('availability-help').textContent = 'Automatic availability uses a public away note, return date or end time. When the window ends, the away notice stops.';
  }
  el('enabled').checked = rule.enabled;
  el('wording').value = rule.text;
  el('greeting').value = rule.greeting;
  el('include-availability').checked = rule.include_availability;
  el('starts').value = localValue(rule.start ? new Date(rule.start) : new Date());
  el('ends').value = localValue(rule.end ? new Date(rule.end) : new Date(Date.now() + 86400000));
  el('everyone').checked = !rule.enabled || rule.everyone;
  el('account-hint').textContent = data.ending ? 'For the WhatsApp account ending in ' + data.ending : '';
  el('people').replaceChildren();
  for (const contact of data.contacts) {
    const label = document.createElement('label'), input = document.createElement('input');
    input.type = 'checkbox';
    input.value = contact.id;
    input.checked = rule.contacts.includes(contact.id);
    label.className = 'check-row';
    label.append(input, document.createTextNode(contact.label));
    el('people').append(label);
  }
  el('zone').textContent = 'Times shown in ' + Intl.DateTimeFormat().resolvedOptions().timeZone + '.';
  fields();
  preview(0);
  el('save').disabled = false;
}

el('away-form').oninput = changed;
el('edit-full').onclick = () => {
  if (!directPreview) return;
  el('greeting').value = directPreview;
  el('include-availability').checked = false;
  changed();
  el('greeting').focus();
};
el('reset-greeting').onclick = () => {
  el('greeting').value = defaultGreeting;
  el('include-availability').checked = true;
  changed();
  el('greeting').focus();
};
el('away-form').onsubmit = async event => {
  event.preventDefault();
  if (el('save').disabled) return;
  el('save').disabled = true;
  const enabled = el('enabled').checked;
  const everyone = el('everyone').checked;
  const disable = savedEnabled && !enabled;
  const payload = {
    enabled, revision, everyone,
    start: enabled ? iso('starts') : null,
    end: enabled ? iso('ends') : null,
    text: el('wording').value,
    contacts: Array.from(el('people').querySelectorAll('input:checked'), c => c.value)
  };
  if (everyone) {
    payload.greeting = el('greeting').value;
    payload.include_availability = el('include-availability').checked;
  }
  el('away-form').inert = true;
  try {
    const result = await api('/api/control/save_away', payload);
    revision = result.revision;
    savedEnabled = result.enabled;
    el('greeting').value = result.greeting;
    el('include-availability').checked = result.include_availability;
    fields();
    preview(0);
    el('result').textContent = enabled ? 'Away settings saved.' :
      disable ? 'Away replies are off.' : everyone ? 'Greeting saved. Away replies remain off.' : 'Away replies are off.';
  } catch (error) {
    el('result').textContent = error.message;
  } finally {
    el('away-form').inert = false;
    el('save').disabled = false;
  }
};
load().catch(error => { el('result').textContent = error.message; });
