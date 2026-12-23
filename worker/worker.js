const agents = {
  atlas: {
    name: 'Atlas',
    role: 'Business Analyst',
    missions: {
      'portfolio-review': {
        title: 'Portfolio Review',
        brief: 'Compare three initiatives and identify the strongest next investment.',
        summary: 'Pilot the self-service portal first. It has the highest modeled annual contribution after operating costs.',
        metrics: [['Annual contribution', '$84k'], ['Payback period', '8 months'], ['Options reviewed', '3']],
        findings: [
          ['Self-service portal', '$84k modeled annual contribution after operating costs.'],
          ['Reporting automation', '$61k modeled contribution with the lowest rollout complexity.'],
          ['Partner integration', '$46k modeled contribution and the greatest schedule uncertainty.'],
        ],
        nextStep: 'Validate portal adoption and support costs with a four-week pilot.',
      },
      'margin-scan': {
        title: 'Margin Scan',
        brief: 'Find the largest margin pressure in a simulated operating budget.',
        summary: 'Rework is the largest addressable cost in the sample workflow. Reducing rework is the first priority.',
        metrics: [['Gross margin', '42%'], ['Monthly rework', '$12.4k'], ['Target reduction', '20%']],
        findings: [
          ['Rework concentration', 'Two intake categories account for most repeat handling.'],
          ['Pricing signal', 'Rush orders carry lower margins despite higher unit prices.'],
          ['Baseline gap', 'Manual exception handling is missing from the current cost model.'],
        ],
        nextStep: 'Measure rework hours by intake category before changing the pricing model.',
      },
    },
  },
  nova: {
    name: 'Nova',
    role: 'Innovation Specialist',
    missions: {
      'concept-sprint': {
        title: 'Concept Sprint',
        brief: 'Compare three concepts for improving an internal service.',
        summary: 'Prototype Guided Intake first. It addresses the clearest user friction with the smallest build effort.',
        metrics: [['Concepts', '3'], ['Prototype window', '5 days'], ['Interview target', '6']],
        findings: [
          ['Guided Intake', 'Use a short question flow to route incoming requests.'],
          ['Shared Queue', 'Give teams one place to view and triage requests.'],
          ['Status Digest', 'Send stakeholders a concise summary of open requests.'],
        ],
        nextStep: 'Test a clickable intake prototype with six people who submit requests regularly.',
      },
      'experiment-design': {
        title: 'Experiment Design',
        brief: 'Design a test for a new employee onboarding flow.',
        summary: 'Compare the existing checklist with a guided onboarding flow and measure first-task completion.',
        metrics: [['Trial window', '14 days'], ['Participants', '20'], ['Success threshold', '+15 pts']],
        findings: [
          ['Primary outcome', 'Measure first-task completion within 48 hours.'],
          ['Comparison groups', 'Assign participants to the existing checklist or the guided flow.'],
          ['Guardrail', 'Track support requests per participant in both groups.'],
        ],
        nextStep: 'Agree on the measurement window and define completion before recruiting.',
      },
    },
  },
  orion: {
    name: 'Orion',
    role: 'Project Manager',
    missions: {
      'delivery-plan': {
        title: 'Delivery Plan',
        brief: 'Sequence the milestones for an internal dashboard rollout.',
        summary: 'Start with API contract approval, then run a controlled pilot before the wider release.',
        metrics: [['Milestones', '4'], ['Delivery window', '6 weeks'], ['Critical dependency', 'API contract']],
        findings: [
          ['Week 1', 'Approve scope, API contract, and success measures.'],
          ['Weeks 2–4', 'Build the dashboard and validate the integration.'],
          ['Weeks 5–6', 'Pilot with one team, then release after review.'],
        ],
        nextStep: 'Assign owners to API approval and pilot readiness.',
      },
      'risk-review': {
        title: 'Risk Review',
        brief: 'Prioritize delivery risks and give each one a mitigation.',
        summary: 'Late access to test data is the highest-priority delivery risk and needs a deadline this week.',
        metrics: [['Risks reviewed', '3'], ['High priority', '1'], ['Next review', '7 days']],
        findings: [
          ['Test data access · high', 'Assign an access owner and prepare a synthetic fallback dataset.'],
          ['Scope drift · medium', 'Run a weekly change review against acceptance criteria.'],
          ['Pilot coverage · medium', 'Confirm participants from each operating role early.'],
        ],
        nextStep: 'Confirm the test data owner and escalation date at the next project check-in.',
      },
    },
  },
};

const headers = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type',
  'Content-Type': 'application/json; charset=utf-8',
  'Cache-Control': 'no-store',
};

const catalog = Object.entries(agents).map(([id, agent]) => ({
  id, name: agent.name, role: agent.role,
  missions: Object.entries(agent.missions).map(([missionId, { title, brief }]) => ({
    id: missionId, title, brief,
  })),
}));

export default {
  async fetch(request) {
    const { pathname } = new URL(request.url);
    const meta = { requestId: crypto.randomUUID(), timestamp: new Date().toISOString() };
    const json = (data, status = 200, extra = {}) =>
      Response.json({ ...meta, ...data }, { status, headers: { ...headers, ...extra } });
    const error = (status, code, message, extra) => json({ error: { code, message } }, status, extra);

    const isCatalog = pathname === '/' || pathname === '/api/status';
    const isMission = pathname === '/api/missions';
    if (!isCatalog && !isMission) return error(404, 'NOT_FOUND', 'This endpoint does not exist.');
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers });
    }
    const method = isCatalog ? 'GET' : 'POST';
    if (request.method !== method) {
      return error(405, 'METHOD_NOT_ALLOWED', `Use ${method} for this endpoint.`, { Allow: `${method}, OPTIONS` });
    }
    if (isCatalog) {
      return json({ service: "Liat's AI Mission Control", mode: 'educational-simulation', agents: catalog });
    }

    if (!/^application\/json\s*(?:;|$)/i.test(request.headers.get('Content-Type') || '')) {
      return error(415, 'UNSUPPORTED_MEDIA_TYPE', 'Send a JSON request body.');
    }
    let input;
    try {
      input = await request.json();
    } catch {
      return error(400, 'INVALID_JSON', 'The request body must be valid JSON.');
    }
    const { agentId, missionId } = input ?? {};
    if (typeof agentId !== 'string' || typeof missionId !== 'string' || !agentId.trim() || !missionId.trim()) {
      return error(400, 'MISSING_PARAMETERS', 'Provide agentId and missionId as nonempty strings.');
    }
    if (!Object.hasOwn(agents, agentId)) {
      return error(422, 'UNKNOWN_AGENT', 'Choose an agent from the mission catalog.');
    }
    const agent = agents[agentId];
    if (!Object.hasOwn(agent.missions, missionId)) {
      return error(422, 'UNKNOWN_MISSION', 'Choose a mission assigned to this agent.');
    }
    const { title, summary, metrics, findings, nextStep } = agent.missions[missionId];
    return json({
      mode: 'educational-simulation',
      agent: { id: agentId, name: agent.name, role: agent.role },
      mission: { id: missionId, title },
      result: {
        summary,
        metrics: metrics.map(([label, value]) => ({ label, value })),
        findings: findings.map(([title, detail]) => ({ title, detail })),
        nextStep,
      },
    });
  },
};
