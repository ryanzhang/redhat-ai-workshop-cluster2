const { spawn } = require('node:child_process')
const fs = require('node:fs')
const http = require('node:http')
const path = require('node:path')

const rootDir = path.resolve(__dirname, '..')
const contentDir = path.join(rootDir, 'content')
const outputDir = path.join(rootDir, 'www')
const port = Number(process.env.PORT || 8000)
const clients = new Set()
let buildProcess
let buildAgain = false
let buildTimer

function notifyReload() {
  for (const client of clients) client.write('event: reload\ndata: {}\n\n')
}

function scheduleBuild(delay = 500) {
  clearTimeout(buildTimer)
  buildTimer = setTimeout(() => {
    if (buildProcess) {
      buildAgain = true
      return
    }

    console.log('[preview] Rebuilding site...')
    buildProcess = spawn(
      process.execPath,
      [
        path.join(rootDir, 'node_modules', '@antora', 'cli', 'bin', 'antora'),
        '--log-failure-level',
        'error',
        'site.yml',
      ],
      {
        cwd: rootDir,
        stdio: 'inherit',
      }
    )

    buildProcess.on('error', (error) => {
      console.error('[preview] Build could not start:', error)
      buildProcess = undefined
      scheduleQueuedBuild()
    })

    buildProcess.on('exit', (code, signal) => {
      buildProcess = undefined
      if (code === 0) {
        console.log('[preview] Build complete; refreshing connected browsers.')
        notifyReload()
      } else {
        console.error(`[preview] Build failed (exit ${code}, signal ${signal || 'none'}).`)
      }
      scheduleQueuedBuild()
    })
  }, delay)
}

function scheduleQueuedBuild() {
  if (!buildAgain) return
  buildAgain = false
  scheduleBuild(100)
}

function contentType(filePath) {
  const types = {
    '.css': 'text/css; charset=utf-8',
    '.gif': 'image/gif',
    '.html': 'text/html; charset=utf-8',
    '.ico': 'image/x-icon',
    '.jpeg': 'image/jpeg',
    '.jpg': 'image/jpeg',
    '.js': 'text/javascript; charset=utf-8',
    '.json': 'application/json; charset=utf-8',
    '.png': 'image/png',
    '.svg': 'image/svg+xml',
    '.webp': 'image/webp',
    '.woff': 'font/woff',
    '.woff2': 'font/woff2',
  }
  return types[path.extname(filePath).toLowerCase()] || 'application/octet-stream'
}

const server = http.createServer((request, response) => {
  let pathname
  try {
    pathname = decodeURIComponent(new URL(request.url, 'http://localhost').pathname)
  } catch {
    response.writeHead(400).end('Bad Request')
    return
  }

  if (pathname === '/__preview/events') {
    response.writeHead(200, {
      'Cache-Control': 'no-cache',
      Connection: 'keep-alive',
      'Content-Type': 'text/event-stream',
    })
    response.write(': connected\n\n')
    clients.add(response)
    request.on('close', () => clients.delete(response))
    return
  }

  if (request.method !== 'GET' && request.method !== 'HEAD') {
    response.writeHead(405, { Allow: 'GET, HEAD' }).end('Method Not Allowed')
    return
  }

  const relativePath = pathname.replace(/^[/\\]+/, '') || 'modules/index.html'
  let filePath = path.resolve(outputDir, relativePath)
  if (filePath !== outputDir && !filePath.startsWith(outputDir + path.sep)) {
    response.writeHead(403).end('Forbidden')
    return
  }

  try {
    if (fs.statSync(filePath).isDirectory()) filePath = path.join(filePath, 'index.html')
    let body = fs.readFileSync(filePath)
    const type = contentType(filePath)
    if (type.startsWith('text/html')) {
      body = Buffer.from(
        body.toString('utf8').replace(
          /<\/body>/i,
          '<script>new EventSource("/__preview/events").addEventListener("reload",()=>location.reload())</script></body>'
        )
      )
    }
    response.writeHead(200, {
      'Cache-Control': 'no-cache',
      'Content-Length': body.length,
      'Content-Type': type,
    })
    if (request.method === 'HEAD') response.end()
    else response.end(body)
  } catch (error) {
    if (error.code === 'ENOENT' || error.code === 'ENOTDIR') {
      response.writeHead(404).end('Not Found')
      return
    }
    console.error('[preview] Request failed:', error)
    response.writeHead(500).end('Internal Server Error')
  }
})

fs.watch(contentDir, { recursive: true }, (eventType, fileName) => {
  console.log(`[preview] Source changed: ${fileName || eventType}`)
  scheduleBuild()
})
fs.watch(path.join(rootDir, 'site.yml'), () => {
  console.log('[preview] site.yml changed')
  scheduleBuild()
})

server.listen(port, '127.0.0.1', () => {
  console.log(`[preview] Serving http://localhost:${port}/modules/index.html`)
  scheduleBuild(0)
})
