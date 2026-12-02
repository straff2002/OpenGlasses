# Plan NR — The Company's Own AI (Field Assist on the AI a company's IT has approved, signed in with Microsoft Entra, and nothing sent to an AI service the company didn't approve)

**Status:** 📝 Drafted 2026-12-02. Nothing built. Docs only. The owner took all 10 decisions as
recommended the same day.
**Track:** Field Assist for companies.
**Builds on:**
- Plan [CT](CT-org-configuration-profiles.md): the signed company profile, its `aiModel`, the review
  sheet, `PolicyEnvelope` and Managed App Configuration.
- Plan [ND](ND-company-settings-from-the-portal.md): company settings in the portal, `aiChoices`, and
  the sealed company AI key (`credentials.aiModel`).
- Plan [NK](NK-clinic-stock-in-the-clinics-own-workbook.md): `EntraOAuth`, the app's Microsoft sign-in
  (PKCE, `avenkin-entra://auth`, Keychain-held tokens, refresh).
- Plan [GC](GC-openai-responses-reasoning.md): `OpenAIRouteSelector`, which already handles an Azure
  `…/openai/v1` base address.
- Cloud AI Sharing (`CloudProcessingConsent`) and `NetworkRouteRegistry`, with Medical Compliance's
  Local Only rule (`MedicalLLMRoutingPolicy`, `MedicalRoutePolicy`) as the model for an enforced rule.

---

## Trigger

A partner, 2026-12-02, after talking to companies: larger firms run their own AI tools, and smaller
firms on Microsoft allow only the AI their IT department has approved, usually Copilot because it sits
inside their Microsoft environment. The question is whether Field Assist can work inside a customer's
approved Microsoft setup. Copilot itself isn't required.

The owner's direction the same day: Field Assist can attach to any OpenAI-compatible endpoint, with
OAuth built in where a company needs it. Where a company has an IT department and Entra, the company
adds the details during setup and staff just sign in.

## What we can tell customers now

Until this plan is built, a partner may say:

> We can explore integrating Field Assist with your Microsoft environment. Azure AI is the main option
> for running the AI, with Copilot or Work IQ as possible ways to bring in company information. The
> options depend on your setup, licensing and IT policies, and would need some development and
> testing.

Not yet: that it works with Copilot today, that Copilot can run Field Assist, that a Copilot licence
covers it, or that everything stays inside Microsoft.

## Why Copilot isn't the model

Checked against Microsoft's documentation on 2026-12-02:

- **Microsoft 365 Copilot Chat API** (Graph `/beta/copilot/conversations`): included with a Microsoft
  365 Copilot licence, but a preview, and Microsoft doesn't support `/beta` in production. A message is
  text only, and there's no way to offer it the app's tools or a system prompt of ours. It searches
  company data and the web by default, and web search is turned off one message at a time. It needs
  seven delegated Graph permissions, including mail, Teams chats and meeting transcripts.
- **Work IQ REST API** (generally available since June 2026; Microsoft's recommended base for new
  work): the same answer-only shape. Microsoft's Copilot Credits Guide (December 2026) says Work IQ
  APIs aren't included in the Copilot licence; they're billed in Copilot Credits.
- **A Copilot Studio agent**: the company builds and publishes it, Microsoft's client library has no
  Swift version, and the agent runs on Microsoft's side, so the phone's tools aren't available to it.

Every safety property the app relies on (tool-backed readings, the reply checks, vault-only jobs,
manual citations) needs a model that calls our tools. Copilot and Work IQ can't be that model. They may
still be useful later as a source of company information (see [Not in scope](#not-in-scope)).

**Azure AI (Microsoft Foundry)** is the Microsoft option that fits: OpenAI-compatible Chat Completions
and Responses at `https://<resource>.openai.azure.com/openai/v1` or
`https://<resource>.services.ai.azure.com/openai/v1`, with function tools and image input on current
models, an API key or a Microsoft Entra token (scope `https://ai.azure.com/.default`, and the user
holds the **Cognitive Services User** role on the resource). A company may also put its own gateway in
front (Azure API Management or similar) that checks its own Entra tokens. The same connection serves a
company's private AI, if it speaks the OpenAI format with tools and images.

## What exists today (read on `origin/main` d99a59557 and the licence repository at b5b8327)

- **The connection.** `LLMProvider.custom` sends Chat Completions (or Responses, when the base address
  ends `/responses`) to any address, with an optional `Authorization: Bearer <key>`
  (`LLMService.openAICompatibleAuthorization`). No other header and no OAuth.
- **Azure details.** `LLMService.usesMaxCompletionTokens` knows `*.openai.azure.com` but not
  `*.services.ai.azure.com`, so a reasoning model on the newer address gets `max_tokens`, which Azure
  refuses on Chat Completions. Photos follow `ModelConfig.inferredSupportsVision`, a guess from the
  model name, and an Azure deployment can have any name. Neither is tested against Azure.
- **The profile.** `ConfigProfile.aiModel` carries `{provider, model, baseURL, name}`; a `custom` model
  must name an HTTPS address. The key is typed on the phone, or opened from the sealed
  `credentials.aiModel`. Managed App Configuration (Intune, Jamf) already delivers the profile.
- **The portal.** The company administrator picks `aiModel` from the models **we** listed in the
  company's preset; an address the preset doesn't list can't be entered (ND's table). There's no field
  for a sealed AI key and none for Entra.
- **Microsoft sign-in.** `EntraOAuth` serves only the clinic workbook: authority `organizations`, fixed
  Graph scopes, a client id that's either ours (`AvenkinEntraClientID`, empty in every build so far) or
  the clinic's own.
- **What a company can't do yet.** Nothing keeps AI on the company's endpoint:
  - The model cascade (`ModelFallbackChain.candidates`) can hop to any saved model that Cloud AI
    Sharing doesn't refuse, and a photo can go to the chosen Vision model.
  - Locking the AI settings category hides the controls but doesn't remove models already saved.
  - A question's speech is recognised by Apple, on the phone or on Apple's servers
    (`PrivateRecognitionPolicy`). `cloudDictationEnabled` stops only other dictation services.
  - Web search, cloud voices and the live voice modes each have their own providers.
- **The chokepoint to build on.** Every outside AI request already passes Cloud AI Sharing
  (`CloudProcessingConsent.authorize` / `consentedData`) by origin and scope: conversation, spoken
  replies, speech transcription, live voice and camera, web search. `NetworkRouteRegistry` names every
  network route the app can start, with its data classes and a `medicalPolicy`, and its tests fail on
  any transport that isn't registered.

## Goal

A company's IT department can:

1. Name its AI endpoint, model and sign-in in setup (the portal, or Intune), without us adding it to a
   preset first.
2. Have staff sign in with their own Microsoft account, with no shared key, or supply a key if it prefers.
3. Switch on a rule that sends the phone's AI processing only to the services it approved, with the app
   saying plainly when that means something can't be done.
4. Read, in the review sheet, exactly what else the phone still connects to.

## Design

### 1 · The company AI rule (`CompanyAIBoundary`)

A new profile field, `aiBoundary`, a company-owned value:

```json
"aiBoundary": {
  "approvedOrigins": ["https://contoso-ai.openai.azure.com"],
  "allowAppleServerSpeech": false,
  "allowOnDeviceModels": true
}
```

- **`approvedOrigins`** always includes the origin of the profile's `aiModel`. A company may add others
  (a second endpoint, an approved search service).
- **Enforced at the chokepoint.** `CloudProcessingConsent` refuses, without asking, any origin not in
  the list while the rule is on, for every scope. The refusal is its own `CloudProcessingRefusal` case,
  with the sentence "Your company allows AI only through its own service." Every existing
  `authorize`/`consentedData` caller then fails closed without a change of its own.
- **Routes.** Each `NetworkRoute` gains `companyPolicy`, next to `medicalPolicy`:
  - `aiProcessing`: carries audio, transcripts, frames or prompt text to an AI service. Refused unless
    approved.
  - `companyInfrastructure`: the licence check, profile refresh, company vault catalog, company
    portal, report delivery to the company's own addresses, and the company's connectors (Workiz, its
    stock system). These stay allowed, and the review sheet lists them.
  - `contentFree`: model downloads, catalogs, health checks.

  A new guard test fails on any route that carries content without declaring a `companyPolicy`, as
  `MedicalRoutePolicy` does today.
- **Model choice.** `CompanyAIRoutingPolicy` (pure, like `MedicalLLMRoutingPolicy`): with the rule
  on, the cascade, the Vision model, summaries, the intent classifier and every other model call may use
  only the company's model or, when `allowOnDeviceModels`, an on-device model (nothing leaves the
  phone). Saved models outside the rule stay saved but can't be used, and the AI models list says why.
- **Speech in.** With the rule on and `allowAppleServerSpeech` false, every `SFSpeechRecognizer`
  request sets `requiresOnDeviceRecognition`. Where the phone's language can't recognise on the
  phone, the app says so once and offers typing (decision 2). Cloud dictation services are refused at
  the chokepoint.
- **Speech out.** Cloud voices are refused unless approved; Apple's on-device voices are used.
- **Web search.** Off unless a search service's origin is approved. The provider's own web search
  follows the model's origin.
- **Live voice modes.** Off in this plan (decision 10).
- **Failing closed.** When the company's endpoint fails, the turn may go to an on-device model if
  allowed. Otherwise it ends with a spoken and written line naming the company's service, and never a
  hop to another cloud model.

### 2 · The connection in the profile

`ConfigProfile.AIModel` gains optional fields:

```json
"aiModel": {
  "provider": "custom",
  "model": "field-assist-gpt",
  "baseURL": "https://contoso-ai.openai.azure.com/openai/v1",
  "name": "Contoso AI",
  "capabilities": { "tools": true, "images": true, "route": "chatCompletions" },
  "auth": {
    "kind": "entra",
    "tenantId": "<GUID>",
    "clientId": "<GUID>",
    "scope": "https://ai.azure.com/.default"
  },
  "header": "api-key"
}
```

- **`capabilities`** replaces the name guesses for a company model. Absent means the connection test
  (§4) decides.
- **`auth.kind`**: `key` (typed or sealed, as now), `entra` (§3), or `none` (a gateway on a private
  network that needs no credential, decision 6).
- **`header`** (decision 6): the name of the header a gateway expects the key in, instead of
  `Authorization: Bearer`. The value is still a key, typed or sealed, never in the profile.
- **Azure address classes.** `usesMaxCompletionTokens` and the route selector recognise
  `*.openai.azure.com`, `*.services.ai.azure.com` and `*.cognitiveservices.azure.com`, table-tested.
- **The contract.** `ProfileContract` (`Tools/LicenceIssuance`) accepts the fields, checks the GUIDs
  and the scope's shape, refuses `auth` without a custom provider, and refuses a `header` naming
  `Host`, `Cookie` or another hop-by-hop header.

### 3 · Entra sign-in for the AI

- **Generalise `EntraOAuth`.** It takes a tenant (the profile's `tenantId`; `organizations` for the
  clinic workbook, unchanged), a scope set, and a client id. The token request guard
  (`isTokenRequest`) checks against the configured scopes. `offline_access` is always added, for the
  refresh token.
- **Whose app registration** (decision 4): the company's own, named in the profile, or ours, a
  multi-tenant public client. Either way the redirect is `avenkin-entra://auth`, which is already
  registered in the app.
- **Tokens.** Kept in their own device-only Keychain item (`companyAI.connection`), registered with
  `DataStoreRegistry`, erased on leaving the company and on revocation. They're refreshed five minutes
  before expiry, and a 401 refreshes once, then asks the person to sign in again. Tokens are never
  logged, and their descriptions are redacted (as `EntraOAuth.Credentials` already is).
- **On the phone.** The managed first run gains one page: "Sign in with your work account", in place
  of the key page. Refusals reuse `EntraOAuth.refusalSentence`, with one new case for an account
  missing its role on the AI resource ("Your company hasn't given your account access to its AI
  service yet.").
- **What it can't satisfy.** Conditional Access that requires Microsoft Authenticator as a broker or an
  Intune app protection policy needs Microsoft's own libraries (MSAL with the broker, the Intune App
  SDK). This plan names the refusal ("Your company's sign-in rules need a Microsoft app this version of
  Avenkin doesn't support yet.") and leaves the work to [Not in scope](#not-in-scope).

### 4 · The connection test

A Test connection step on the phone, run once after setup and whenever the profile's `aiModel` changes.
It sends three small requests to the company's endpoint, and only there:
1. A one-line text prompt.
2. The same prompt with one trivial tool schema, checking that the model calls it.
3. A blank 64-pixel image, sent only when the profile doesn't say images are off.

The result (text, tools, images: yes, no or failed, with the error's case name) is shown on the
company's row and in the support report. It sets the model's capabilities where the profile left them
open. A company model that can't call tools is refused for Field Assist, with the reason given.

### 5 · Setup in the portal

- The company administrator's AI section gains **Your own AI service**: address, model, sign-in kind,
  tenant id, client id, scope, header name, capabilities, and the approved origins. It's offered only
  when the company's preset allows it (decision 3).
- A key entered there is sealed as `credentials.aiModel`, which the app already opens. The portal
  never shows it again.
- The portal can't reach a private endpoint, so it doesn't test the connection; the phone does (§4).
- The review sheet on the phone shows the endpoint's host, the sign-in kind, "AI only through your
  company's service" with the rule on, and the list of company infrastructure routes that stay open.

### 6 · What the person is told

The company's endpoint is still an outside service, and the person's voice and photos go there. Cloud
AI Sharing shows its usual disclosure for it once, marked "Approved by <company>" (decision 5). With
the rule on, the Cloud AI Sharing screen lists every other service as "Not allowed by <company>"
rather than hiding it.

## Phases

- **P0 — The company AI rule and the Azure address fix (headless).** `aiBoundary` on `ConfigProfile`
  and `PolicyEnvelope`; `CompanyAIBoundary`, `CompanyAIRoutingPolicy` and the chokepoint refusal;
  `companyPolicy` on every `NetworkRoute`, with its guard test; the cascade, Vision model, voice, web
  search, live modes and dictation gates; on-device speech under the rule; the fail-closed line; the
  Azure host classes. Unit tests only.
- **P1 — The connection in the profile and portal.** `aiModel.capabilities`, `auth`, `header`; the
  contract in `Tools/LicenceIssuance`; the portal's **Your own AI service** section (licence repository) and sealed key; the
  review sheet lines; the connection test. Includes the catalog strings for the new text.
- **P2 — Entra sign-in for the AI.** Generalised `EntraOAuth` (the clinic workbook keeps its exact
  behaviour, covered by its existing tests); the `companyAI.connection` store; the credential provider
  for `custom` with refresh and one retry on 401; the managed first run's sign-in page.
- **P3 — A real tenant.** Our own test tenant: an Azure resource with a current model, Entra sign-in
  with MFA, one Conditional Access policy that requires MFA, and a gateway variant. Then one customer's
  tenant with their IT department. Phone checks: setup through the portal and through Intune, the
  connection test, a job with readings and a photo, the rule refusing a saved cloud model, the
  endpoint down, the token expiring mid-job.

## Not in scope

- **Copilot or Work IQ as the model** (see [Why Copilot isn't the model](#why-copilot-isnt-the-model)).
- **Company information from Microsoft 365** (the Retrieval API, which a Copilot licence covers for
  licensed users, or Work IQ, billed in credits): a possible later tool that finds a company's
  SharePoint documents for the company's own model. Its own plan, when a customer asks, with its own
  consent and with vault-only jobs kept out.
- **Microsoft Authenticator broker and Intune app protection** (MSAL and the Intune App SDK): their
  own plan, when a customer's Conditional Access requires them.
- **Other identity providers** (Okta, Auth0, Google Workspace): the generalised sign-in is OAuth with
  PKCE and could take a generic OpenID Connect issuer later (decision 7).
- **A VPN or client certificates** to reach the endpoint: the phone reaches it as any HTTPS service;
  a company's VPN on the phone is the company's.
- **Live voice modes on a company's realtime endpoint.**

## Decisions for the owner

All 10 were taken as recommended by the owner on 2026-12-02.

1. **What the rule covers.** *Recommended:* AI processing only, with company infrastructure routes
   listed in the review sheet, not refused. The alternative, refusing every route not approved, would
   stop the licence check and profile refresh.
2. **Apple's speech servers under the rule.** *Recommended:* on-device recognition only, unless the
   company sets `allowAppleServerSpeech`. Where the language can't recognise on the phone, the person
   is offered typing. The alternative keeps Apple's servers allowed and says so in the review sheet.
3. **Who may enter an AI address.** *Recommended:* the company administrator, when its preset allows
   "own AI service". The address must be HTTPS, is shown in the review sheet, and is tested by the
   phone. Today only our preset can list an address.
4. **Whose app registration.** *Recommended:* support both. Ours is the default, so a company only
   consents; theirs is for companies whose rules require it. Ours needs publisher verification first
   (decision 8).
5. **Consent under the rule.** *Recommended:* the person still sees Cloud AI Sharing's disclosure for
   the company's endpoint, marked as approved by the company. Choosing Not now leaves the phone without
   cloud AI on jobs and says why. The alternative is the profile granting it with no question.
6. **Gateways: header name and no credential.** *Recommended:* allow one custom header for the key, and
   `auth.kind: none` only for an address on a private network (`NetworkEndpointClass` already tells
   them apart).
7. **Other identity providers.** *Recommended:* not in this plan; keep the sign-in generic enough to add
   OpenID Connect later.
8. **Publisher verification.** *Recommended:* yes, before the first customer uses our registration. It's
   free, and needs a Microsoft AI Cloud Partner Program account whose verified domain matches the
   app's publisher domain (not `onmicrosoft.com`).
9. **When the company's endpoint is down.** *Recommended:* an on-device model may answer when the
   company allows on-device models; otherwise the turn ends with the company's service named. Never a
   hop to another cloud.
10. **Live voice modes under the rule.** *Recommended:* off in this plan.

## Risks

- **Direct Entra tokens to Azure from a phone are untested here.** Microsoft documents keyless access
  with `https://ai.azure.com/.default` and the Cognitive Services User role, and its architecture
  guidance puts a gateway in front for clients outside Azure. If the direct path fails, P3 falls back to
  the gateway pattern, which P1's header and P2's scope already cover.
- **Conditional Access.** Many Microsoft companies require compliant devices or app protection; the
  plain browser sign-in may then be refused. P3 checks which policies pass.
- **Model variance.** "OpenAI-compatible" endpoints differ on tools, images, reasoning settings and
  token parameters. The connection test and the explicit capabilities guard against the worst of it;
  Plan [NQ](NQ-one-conversation-suite-for-every-model.md)'s suite can then run against the company's
  model.
- **Over-promising.** Sales wording stays as in [What we can tell customers now](#what-we-can-tell-customers-now)
  until P3 passes on a real tenant.
