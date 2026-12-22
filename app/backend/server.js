'use strict';

const express = require('express');
const { Pool } = require('pg');

function createApp(pool) {
  const app = express();
  app.use(express.json());

  app.get('/health', async (_request, response) => {
    try {
      await pool.query('SELECT 1');
      response.status(200).json({ status: 'ok', database: 'ok' });
    } catch (error) {
      console.error('ERROR Database health check failed:', error.message);
      response.status(503).json({ status: 'error', database: 'unavailable' });
    }
  });

  app.get('/api/status', async (_request, response) => {
    try {
      const result = await pool.query('SELECT current_timestamp AS checked_at');
      response.json({ service: 'fuchka-api', database: 'connected', checkedAt: result.rows[0].checked_at });
    } catch (error) {
      console.error('ERROR Status query failed:', error.message);
      response.status(503).json({ service: 'fuchka-api', database: 'unavailable' });
    }
  });

  return app;
}

if (require.main === module) {
  const port = Number(process.env.PORT || 3000);
  const pool = process.env.DATABASE_URL
    ? new Pool({ connectionString: process.env.DATABASE_URL })
    : new Pool();
  const server = createApp(pool).listen(port, '0.0.0.0', () => {
    console.log(`Fuchka API listening on ${port}`);
  });

  async function shutdown() {
    server.close(async (error) => {
      if (error) {
        console.error('ERROR HTTP server shutdown failed:', error);
        process.exitCode = 1;
      }
      await pool.end();
    });
  }

  process.on('SIGTERM', shutdown);
  process.on('SIGINT', shutdown);
}

module.exports = { createApp };
