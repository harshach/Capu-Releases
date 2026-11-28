import { readFile } from 'node:fs/promises'
import assert from 'node:assert/strict'
const expected = (await readFile(process.argv[2], 'utf8')).trim()
let page
for (let attempt = 0; attempt < 60 && !page; attempt++) {
  try {
    const targets = await (await fetch('http://127.0.0.1:9227/json/list')).json()
    page = targets.find(t => t.type === 'page' && t.url === 'https://workspace.capu.invalid/')
  } catch {}
  if (!page) await new Promise(resolve => setTimeout(resolve, 600))
}
assert.ok(page, 'The installed workspace has no embedded page')
const socket = new WebSocket(page.webSocketDebuggerUrl)
await new Promise((ok, fail) => { socket.onopen = ok; socket.onerror = fail })
let n = 0
const pending = new Map()
socket.addEventListener('message', ({data}) => {
  const message = JSON.parse(data)
  const action = pending.get(message.id)
  if (!action) return
  pending.delete(message.id)
  if (message.error) action[1](new Error(message.error.message))
  else action[0](message.result)
})
function send(method, params = {}) {
  const id = ++n
  return new Promise((ok, fail) => {
    pending.set(id, [ok, fail])
    socket.send(JSON.stringify({id, method, params}))
  })
}
async function read(code) {
  const value = await send('Runtime.evaluate', {expression:code,returnByValue:true})
  if (value.exceptionDetails) throw new Error(value.exceptionDetails.exception?.description || value.exceptionDetails.text)
  return value.result.value
}
const pause = ms => new Promise(ok => setTimeout(ok, ms))
async function until(code) {
  for (let n=0; n<150; n++) {
    const state = await read(code)
    if (state) return state
    await pause(300)
  }
  throw new Error('Timed out waiting for visible workspace controls')
}
async function click(js) {
  const position = await until('(()=>{const e='+js+';if(!e||e.disabled)return null; const r=e.getBoundingClientRect();return r.width&&r.height ? {x:r.x+r.width/2,y:r.y+r.height/2}:null})()')
  await send('Input.dispatchMouseEvent',{type:'mouseMoved',...position})
  await send('Input.dispatchMouseEvent',{type:'mousePressed',button:'left',buttons:1,clickCount:1,...position})
  await send('Input.dispatchMouseEvent',{type:'mouseReleased',button:'left',buttons:0,clickCount:1,...position})
}
const status = `JSON.stringify({open:document.querySelector('dialog').open,modal:document.querySelector('dialog').getAttribute('aria-label'),machine:document.querySelector('#machine-name').textContent,choices:Array.from(document.querySelectorAll('dialog button')).map(b=>b.getAttribute('aria-label')||b.textContent).filter(s=>s.length<140),home:document.querySelector('main h1')?.textContent})`
try {
  await send('Page.bringToFront')
  await until("!document.querySelector('dialog').open && document.querySelector('#projects').textContent.includes('Pairing fixture')")
  await click("document.getElementById('machine')")
  console.log('Windows machine picker after click:',await read(status))
  await until("document.querySelector('dialog').open && document.querySelector('dialog').getAttribute('aria-label')==='Machines'")
  const row = "[...document.querySelectorAll('dialog button')].find(b=>b.getAttribute('aria-label')==="+JSON.stringify(expected)+")"
  await click(row)
  await until("!document.querySelector('dialog').open")
  await click("document.getElementById('preferences')")
  const tools = "[...document.querySelectorAll('dialog button')].find(b=>b.textContent.trim()==='Workspace tools')"
  await click(tools)
  console.log('Selected the paired workspace and opened its tools through the installed Windows renderer.')
} catch (error) {
  console.log('State at failure:',await read(status))
  throw error
} finally {
  socket.close()
}
