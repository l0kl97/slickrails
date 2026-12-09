/** @type {import('dependency-cruiser').IConfiguration} */
module.exports = {
  forbidden: [
    {
      name: 'domain-not-to-infra',
      comment: 'ARCHITECTURE.md: domain may not depend on infra',
      severity: 'error',
      from: { path: '^src/domain' },
      to: { path: '^src/infra' },
    },
  ],
};
