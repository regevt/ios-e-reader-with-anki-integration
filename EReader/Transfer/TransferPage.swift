import Foundation

/// The single page served by `TransferServer`. Plain HTML + JS, no dependencies,
/// so it works in any browser on Linux, Windows, macOS or a phone.
enum TransferPage {
    static let html = #"""
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>EReader — Wi-Fi Transfer</title>
<style>
  :root { color-scheme: light dark; --accent: #b0662e; --line: rgba(128,128,128,.25); }
  * { box-sizing: border-box; }
  body { font: 16px/1.5 -apple-system, system-ui, "Segoe UI", Ubuntu, Roboto, sans-serif; margin: 0; padding: 32px 20px; }
  main { max-width: 760px; margin: 0 auto; }
  h1 { font-size: 26px; margin: 0 0 4px; }
  p.sub { margin: 0 0 24px; opacity: .7; }
  #drop { display: block; border: 2px dashed var(--line); border-radius: 14px; padding: 36px 20px; text-align: center; cursor: pointer; transition: .15s; }
  #drop.over { border-color: var(--accent); background: color-mix(in srgb, var(--accent) 10%, transparent); }
  #drop strong { color: var(--accent); }
  #status { min-height: 24px; margin: 12px 0 28px; font-size: 14px; }
  progress { width: 100%; height: 8px; accent-color: var(--accent); }
  table { width: 100%; border-collapse: collapse; }
  th, td { text-align: left; padding: 10px 6px; border-bottom: 1px solid var(--line); vertical-align: middle; }
  th { font-size: 13px; text-transform: uppercase; letter-spacing: .04em; opacity: .6; }
  td.size { white-space: nowrap; opacity: .7; font-variant-numeric: tabular-nums; }
  td.actions { white-space: nowrap; text-align: right; }
  a, button.link { color: var(--accent); background: none; border: 0; font: inherit; cursor: pointer; padding: 0 0 0 12px; text-decoration: none; }
  .empty { opacity: .6; padding: 20px 6px; }
</style>
</head>
<body>
<main>
  <h1>EReader</h1>
  <p class="sub">Add, download or remove books on your iPhone. Keep the Wi-Fi Transfer screen open on the phone.</p>

  <label id="drop">
    <input id="picker" type="file" accept=".epub,.pdf,.cbz" multiple hidden>
    <div><strong>Choose books</strong> or drop EPUB / PDF / CBZ files here</div>
  </label>
  <div id="status"></div>

  <table>
    <thead><tr><th>Book</th><th>Size</th><th></th></tr></thead>
    <tbody id="books"><tr><td class="empty" colspan="3">Loading…</td></tr></tbody>
  </table>
</main>
<script>
const drop = document.getElementById('drop');
const picker = document.getElementById('picker');
const status = document.getElementById('status');
const tbody = document.getElementById('books');

const fmtSize = n => n > 1048576 ? (n / 1048576).toFixed(1) + ' MB' : Math.max(1, Math.round(n / 1024)) + ' KB';
const enc = p => p.split('/').map(encodeURIComponent).join('/');
const esc = s => s.replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));

async function refresh() {
  try {
    const books = await (await fetch('/api/books')).json();
    tbody.innerHTML = books.length ? books.map(b => `
      <tr>
        <td>${esc(b.path)}</td>
        <td class="size">${fmtSize(b.size)}</td>
        <td class="actions">
          <a href="/download/${enc(b.path)}">Download</a>
          <button class="link" data-path="${esc(b.path)}">Delete</button>
        </td>
      </tr>`).join('') : '<tr><td class="empty" colspan="3">No books yet.</td></tr>';
  } catch (e) {
    tbody.innerHTML = '<tr><td class="empty" colspan="3">Can\'t reach the phone. Is the Wi-Fi Transfer screen still open?</td></tr>';
  }
}

tbody.addEventListener('click', async e => {
  const path = e.target.dataset && e.target.dataset.path;
  if (!path || !confirm('Delete "' + path + '" from the phone?')) return;
  await fetch('/api/books/' + enc(path), { method: 'DELETE' });
  refresh();
});

function upload(files) {
  files = [...files].filter(f => /\.(epub|pdf|cbz)$/i.test(f.name));
  if (!files.length) { status.textContent = 'Only .epub, .pdf and .cbz files can be added.'; return; }
  const form = new FormData();
  files.forEach(f => form.append('files', f, f.name));
  const xhr = new XMLHttpRequest();
  status.innerHTML = '<progress max="1" value="0"></progress>';
  const bar = status.querySelector('progress');
  xhr.upload.onprogress = e => { if (e.lengthComputable) bar.value = e.loaded / e.total; };
  xhr.onload = () => {
    try {
      const r = JSON.parse(xhr.responseText);
      status.textContent = `Added ${r.saved.length} book(s).` + (r.rejected.length ? ` Skipped: ${r.rejected.join(', ')}` : '');
    } catch { status.textContent = 'Upload failed.'; }
    refresh();
  };
  xhr.onerror = () => { status.textContent = 'Upload failed — is the phone still on the transfer screen?'; };
  xhr.open('POST', '/api/upload');
  xhr.send(form);
}

picker.addEventListener('change', () => { upload(picker.files); picker.value = ''; });
['dragenter', 'dragover'].forEach(t => drop.addEventListener(t, e => { e.preventDefault(); drop.classList.add('over'); }));
['dragleave', 'drop'].forEach(t => drop.addEventListener(t, e => { e.preventDefault(); drop.classList.remove('over'); }));
drop.addEventListener('drop', e => upload(e.dataTransfer.files));

refresh();
</script>
</body>
</html>
"""#
}
