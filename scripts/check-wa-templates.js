// Checks the template names, language and variables in config/whatsapp.js
// against WhatsApp Manager:
//   node scripts/check-wa-templates.js
// Also sends every template, filled with Meta's own example values, to ONE
// number. Use your own phone; each message is real and billed:
//   node scripts/check-wa-templates.js --send 98XXXXXXXX
require('dotenv').config({ path: require('path').join(__dirname, '..', '.env') });
const whatsapp = require('../src/config/whatsapp');

async function main() {
  const { WA_TOKEN, WA_WABA_ID, WA_API_VERSION = 'v25.0' } = process.env;
  if (!WA_TOKEN || !WA_WABA_ID) throw new Error('Set WA_TOKEN and WA_WABA_ID in backend/.env.');
  const sendAt = process.argv.indexOf('--send');
  const to = sendAt > -1 ? process.argv[sendAt + 1] : null;
  if (sendAt > -1 && !to) throw new Error('--send needs a phone number.');
  if (to && !whatsapp.isMetaConfigured()) throw new Error('Set WA_PHONE_NUMBER_ID too.');

  // ponytail: one page of 200; follow paging.next if the account ever has more.
  const response = await fetch(
    `https://graph.facebook.com/${WA_API_VERSION}/${WA_WABA_ID}/message_templates?limit=200&fields=name,status,language,components`,
    { headers: { Authorization: `Bearer ${WA_TOKEN}` } }
  );
  const body = await response.json();
  if (!response.ok) throw new Error(body.error?.message || `Meta answered ${response.status}.`);

  let problems = 0;
  for (const [name, expected] of Object.entries(whatsapp.META_TEMPLATES)) {
    const found = body.data.find((t) => t.name === name && t.language === whatsapp.META_LANGUAGE);
    const component = found?.components.find((c) => c.type === 'BODY');
    const actual = [...new Set([...(component?.text ?? '').matchAll(/\{\{(\w+)\}\}/g)].map((m) => m[1]))];
    let issue = null;
    if (!found) issue = 'not found';
    else if (found.status !== 'APPROVED') issue = found.status;
    else if ([...actual].sort().join() !== [...expected].sort().join()) issue = `variables differ: Meta has ${actual.join(', ')}`;
    console.log(`${issue ? 'FAIL' : 'ok  '} ${name}${issue ? ` - ${issue}` : ''}`);
    if (issue) problems += 1;
    if (issue || !to) continue;

    const examples = component.example?.body_text_named_params ?? [];
    const params = Object.fromEntries(examples.map((e) => [e.param_name, e.example]));
    try {
      // No SMSala template id, so a refusal shows up here instead of falling back.
      await whatsapp.sendTemplateMessage(to, '', '', 'template_check', { name, params });
      console.log('     sent');
    } catch (err) {
      console.log(`     send failed: ${err.message}`);
      problems += 1;
    }
  }
  if (problems) process.exitCode = 1;
}

main().catch((err) => {
  console.error(err.message);
  process.exitCode = 1;
});
