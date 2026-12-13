// Static, fictional data. Nothing on this page connects to a Redis instance.
const screens = [
  ['Keys','Inspect a single order.', 'Find keys by substring or pattern. Switch between tree and list views, pin favorites, edit values, change expiry and watch for changes. Inspect memory, encoding, node, hash slot and TTL.',
    '<pre><b>order:1042</b>     STRING     TTL  3,600 s\n\n{\n  "orderId": <span>1042</span>,\n  "status": <span>"paid"</span>,\n  "items": <span>3</span>,\n  "currency": <span>"EUR"</span>,\n  "total": <span>82.50</span>\n}</pre>'],
  ['Overview','Check your cluster at a glance.', 'See totals for keys, memory, clients and throughput. Compare Redis versions, node roles and key counts across connected endpoints.',
    [['Endpoint','Role','Keys','Memory'],['cache-a:6379','Master','15,902','140 MiB'],['cache-b:6379','Master','14,108','118 MiB'],['cache-c:6379','Master','16,207','151 MiB']]],
  ['Advanced Search','Narrow down a large keyspace.', 'Filter by pattern, node, data type, expiry and memory usage. Search inside value previews and set a scan limit to control the work.',
    [['Key','Type','TTL','Size'],['order:1042','string','1 h','144 B'],['order:1043','string','1 h','208 B'],['order:1044','string','2 h','192 B']]],
  ['CLI','Keep a command close at hand.', 'Use Tab completion, browse command history and save parameterized snippets in collections. Choose a node, filter results, and inspect raw or formatted responses. The CLI supports a guarded subset of Redis commands.',
    '<pre><b>› TYPE order:1042</b>\n<span>string</span>\n\n<b>› TTL order:1042</b>\n<span>3600</span>\n\n<b>› XLEN orders</b>\n<span>1284</span></pre>'],
  ['Streams','Follow an order through a stream.', 'Browse 50 entries per page or follow new messages in Live mode. Filter the current page by ID, field or value. Inspecting entries does not consume or acknowledge them.',
    [['Stream ID','Order','Status'],['1797166554534-0','1042','paid'],['1797166554435-0','1042','accepted'],['1797166554332-0','1042','created']]],
  ['Consumers','Find where processing stopped.', 'Inspect group lag and pending counts. Select a consumer to see delivery attempts and idle time. Manage groups, acknowledge, claim or replay entries, and trim streams. Replay creates a new entry.',
    [['Group','Consumers','Pending','Lag'],['fulfillment',3,2,8],['notifications',2,0,0],['analytics',4,1,3]]],
  ['Pub/Sub','Follow live events.', 'Subscribe to channels or patterns, inspect JSON and track incoming traffic. Pause the display, filter the last 500 messages or export previews. Replay opens the publisher for review. Send publishes the message.',
    [['Time','Channel','Payload'],['10:12:04','orders:paid','{"id":1042}'],['10:12:03','orders:accepted','{"id":1042}'],['10:12:01','orders:created','{"id":1042}']]],
  ['Monitoring','Compare load over time.', 'Follow CPU, memory, throughput, network and cache hit ratio over one, five or fifteen minutes. Pause the charts, compare timestamps and inspect connected clients, slow commands and local write activity.',
    '<svg width="100%" viewBox="0 0 590 194" role="img" aria-label="Example throughput over one minute"><g fill="currentColor" font-size="14"><text x="1" y="18">Throughput · 2,430 ops/s</text><text x="1" y="188">−60 s</text><text x="550" y="188">Now</text></g><path d="M0 50H590 M0 100H590 M0 150H590" stroke="var(--line)"/><path d="M0 132L24 117 42 126 60 95 80 119 103 90 122 107 141 101 158 117 170 81 198 105 225 82 236 93 251 50 269 68 285 42 308 71 327 66 355 102 372 95 389 116 401 82 419 94 440 103 458 64 476 90 490 55 522 76 545 40 567 74 590 54" fill="none" stroke="var(--red)" stroke-width="3" stroke-linejoin="round"/></svg>'],
  ['Diagnostics','Look beyond a slow command.', 'Review topology, primary and replica relationships, replication offset lag and health checks. Group slow log entries by command or client to investigate repeated delays.',
    [['Command','Calls','Average','Max'],['HGETALL',18,'12 ms','41 ms'],['ZRANGE',7,'11 ms','19 ms'],['LRANGE',4,'14 ms','22 ms']]],
  ['Memory Analyzer','Find the largest keys.', 'Sample up to 10,000 matching keys. Sort by size, review keys without expiry or group memory by prefix and type. Results describe the sample only.',
    [['Prefix','Keys sampled','Memory'],['catalog:',124,'48 MiB'],['cart:',310,'12 MiB'],['order:',566,'8 MiB']]],
  ['Compare','Check two versions of a value.', 'Compare key previews within one connection or across two environments. Collection previews cover the first page, and stream previews cover the latest 50 entries.',
    [['Field','Dev','Stage'],['status','pending','paid'],['items',3,3],['total','82.50','82.50']]],
  ['Locks','Inspect lock ownership.', 'Search a known string lock prefix. Check the stored token and remaining TTL, then rescan to compare observations. Only release locks you are authorized to manage.',
    [['Key','Owner token','TTL'],['lock:order:1042','worker-b','12 s'],['lock:cart:395','worker-a','5 s']]],
  ['Data Tools','Move selected data.', 'Export checked keys or a pattern to JSON, CSV or Redis commands. JSON and CSV preserve binary data with Base64. Review the destination before importing.',
    [['Format','Key','Value'],['JSON','Base64','Base64'],['CSV','Base64','Base64'],['Redis','SET NX','Escaped bytes']]],
  ['Value decoder','Read binary values.', 'Inspect text, JSON, hex, Base64, Gzip, MessagePack and supported Go Gob types. For Protobuf, choose a descriptor set and enter a message name. Use JSONPath to isolate fields.',
    '<pre><b>JSONPath</b>\n$.items[0].name\n\n<span>"Coffee beans"</span>\n\n<b>Hex</b>\n43 6F 66 66 65 65</pre>'],
  ['Connections','Separate local work from production.', 'Save multiple connections, assign environment colors and open sessions in tabs. Use standalone Redis, Cluster or Sentinel with ACLs, TLS, client identities or an SSH jump host. Switch databases on standalone and Sentinel connections.',
    [['Connection','Environment','Mode'],['Storefront','Local','Read/write'],['Checkout','Stage','Read only'],['Analytics','Prod','Read only']]],
  ['macOS','Use familiar Mac controls.', 'Switch between light and dark appearance, reopen saved sessions and receive notifications. Lock the app when hidden and require Touch ID or your Mac password before opening production.',
    [['Shortcut','Action'],['⇧ ⌘ N','New connection'],['⌘ K','Quick Open'],['⌘ R','Refresh'],['⇧ ⌘ L','Lock redisos']]]
];
const el = id => document.getElementById(id);
const groups = {0:'Workspace',4:'Messaging',7:'Observability',10:'Utilities',14:'Settings'};
const slug = name => name.toLowerCase().replace(/[^a-z]+/g,'-');
let index = 0;
screens.forEach(([name,title,description],i) => {
  if (groups[i]) el('sidebar').insertAdjacentHTML('beforeend','<div class="label">'+groups[i]+'</div>');
  const button = document.createElement('button');
  button.textContent = name;
  button.onclick = () => select(i);
  el('sidebar').append(button);
  const row = document.createElement('div');
  row.className = 'row';
  const link = document.createElement('a');
  link.href = '#view-' + slug(name);
  link.textContent = name + ' ↗';
  link.onclick = () => { select(i); el('tour').scrollIntoView(); };
  const body = document.createElement('p');
  body.textContent = description;
  row.append(link,body);
  el('guide').append(row);
});
function select(i) {
  index = (i + screens.length) % screens.length;
  const [name,title,description,data] = screens[index];
  const side = el('sidebar');
  const buttons = side.querySelectorAll('button');
  buttons.forEach((button,n) => button.setAttribute('aria-pressed',n===index));
  if (side.scrollWidth > side.clientWidth) side.scrollLeft = buttons[index].offsetLeft - side.offsetLeft - 10;
  const example = typeof data === 'string' ? data : '<table>' + data.map((row,n) => {
    const tag = n ? 'td' : 'th';
    return '<tr>' + row.map(cell => '<'+tag+'>'+cell+'</'+tag+'>').join('') + '</tr>';
  }).join('') + '</table>';
  el('content').innerHTML = '<div class="eyebrow">'+name+'</div><h3>'+title+'</h3><p>'+description+'</p><div class="example">'+example+'</div>';
  el('progress').textContent = String(index+1).padStart(2,'0')+' / '+screens.length;
}
function openLink() {
  const id = screens.findIndex(([name]) => '#view-'+slug(name) === location.hash);
  if (id >= 0) { select(id); el('tour').scrollIntoView(); }
}
el('prev').onclick = () => select(index-1);
el('next').onclick = () => select(index+1);
el('copy').onclick = async () => {
  try {
    await navigator.clipboard.writeText(el('brew').textContent);
    el('copy').textContent = 'Copied';
  } catch {
    window.getSelection().selectAllChildren(el('brew'));
    el('copy').textContent = 'Press ⌘C';
  }
  setTimeout(() => el('copy').textContent = 'Copy',2000);
};
select(0);
openLink();
window.addEventListener('hashchange',openLink);
