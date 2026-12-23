// Set this to the deployed Worker origin when preparing Phase 3.
export const productionWorkerOrigin = 'https://liat-mission-api.liatkaf2003.workers.dev';
export const workerOrigin = ['127.0.0.1', 'localhost'].includes(location.hostname)
  ? 'http://127.0.0.1:8787'
  : productionWorkerOrigin;
