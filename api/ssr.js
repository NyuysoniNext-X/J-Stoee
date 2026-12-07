/**
 * Vercel Serverless Function that delegates to TanStack Start SSR handler.
 * Converts Node.js req/res to Fetch API Request/Response.
 */

import handler from '../dist/server/server.js';

export default async function (req, res) {
  try {
    // Convert Node.js IncomingMessage to Fetch API Request
    const url = new URL(req.url || '/', `https://${req.headers.host || 'localhost'}`);
    
    const fetchRequest = new Request(url.href, {
      method: req.method,
      headers: req.headers,
      body: ['GET', 'HEAD'].includes(req.method) ? undefined : req,
    });

    // Call the TanStack Start SSR handler
    const fetchResponse = await handler.fetch(fetchRequest, {}, {});

    // Convert Fetch API Response back to Node.js response
    res.statusCode = fetchResponse.status;
    
    // Set headers
    fetchResponse.headers.forEach((value, key) => {
      res.setHeader(key, value);
    });

    // Stream the body
    if (fetchResponse.body) {
      const reader = fetchResponse.body.getReader();
      
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        res.write(value);
      }
    }
    
    res.end();
  } catch (error) {
    console.error('SSR handler error:', error);
    res.statusCode = 500;
    res.setHeader('content-type', 'text/html; charset=utf-8');
    res.end('<html><body><h1>Internal Server Error</h1></body></html>');
  }
}
