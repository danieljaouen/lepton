// The Reader's engine (Lepton.Reader.Engine): MuPDF's `mutool run`, as
// the user. One request a line on standard input, one JSON answer a line
// on standard output, in order:
//
//   {"op":"open","path":P,"w":W,"h":H,"em":E}  the document, laid out (EPUB) W x H points
//   {"op":"layout","w":W,"h":H,"em":E}        laid out again (another size of window or text)
//   {"op":"render","page":N,"scale":S,"out":F,"dark":D,"w":W}
//        page N at S pixels a point (or, with W, W pixels wide) into F (PPM),
//        darkened for night reading; its size and links (pixels)
//   {"op":"find","text":T,"from":N,"dir":1|-1}  the next page from N with T, and where on it
//   {"op":"meta","path":P,"cover":F,"w":W}      title and author, and the first page W wide into F
//
// An error is {"error":"..."}; MuPDF's warnings go to standard error.

var doc = null;
var reflow = false;

// Standard output is a pipe, which the C library buffers, and the script
// can't flush it: each answer is written with 8 KiB of spaces after it,
// more than musl's buffer holds, so it goes out at once. (The spaces
// begin the next answer's line: the reader trims them.)
var pad = new Array(8193).join(" ");

function answer(o) { write(JSON.stringify(o) + "\n" + pad); }

function outline(items, depth, out) {
  for (var i = 0; i < items.length; i++) {
    var it = items[i];
    var page = -1;
    try { if (it.uri) page = doc.resolveLink(it.uri); } catch (e) {}
    if (typeof page != "number") page = -1;
    out.push([depth, it.title || "", page]);
    if (it.down) outline(it.down, depth + 1, out);
  }
  return out;
}

function meta(d, key) {
  try { return d.getMetaData(key) || ""; } catch (e) { return ""; }
}

function lay(r) {
  if (reflow) doc.layout(r.w, r.h, r.em);
  return doc.countPages();
}

function draw(page, m, w, h) {
  var pix = new Pixmap(ColorSpace.DeviceRGB, [0, 0, w, h], false);
  pix.clear(255);
  var dev = new DrawDevice(m, pix);
  page.run(dev, Matrix.identity);
  dev.close();
  return pix;
}

function render(r) {
  var page = doc.loadPage(r.page);
  var b = page.getBounds();
  var s = r.w ? r.w / (b[2] - b[0]) : r.scale;
  var w = Math.max(1, Math.round((b[2] - b[0]) * s)), h = Math.max(1, Math.round((b[3] - b[1]) * s));
  var m = Matrix.concat(Matrix.translate(-b[0], -b[1]), Matrix.scale(s, s));
  var pix = draw(page, m, w, h);
  if (r.dark) pix.tint(0xd8d8d8, 0x1c1c1c);
  pix.saveAsPNM(r.out);
  var links = [];
  var ls = page.getLinks();
  for (var i = 0; i < ls.length; i++) {
    var lb = ls[i].getBounds(), uri = ls[i].getURI();
    var to = uri;
    if (!ls[i].isExternal()) {
      try { to = doc.resolveLink(uri); } catch (e) { to = -1; }
      if (typeof to != "number" || to < 0) continue;
    }
    links.push([Math.round((lb[0] - b[0]) * s), Math.round((lb[1] - b[1]) * s), Math.round((lb[2] - b[0]) * s), Math.round((lb[3] - b[1]) * s), to]);
  }
  return { w: w, h: h, scale: s, links: links };
}

function find(r) {
  var n = doc.countPages();
  for (var p = r.from; p >= 0 && p < n; p += r.dir) {
    var page = doc.loadPage(p);
    var hits = page.search(r.text, 500);
    if (hits.length) {
      // (in points from the page's top left corner, as render draws it)
      var b = page.getBounds();
      var rects = [];
      for (var i = 0; i < hits.length; i++) {
        // (a hit is a list of quads, one a line it spans: [ulx, uly, urx, ury, llx, lly, lrx, lry])
        for (var j = 0; j < hits[i].length; j++) {
          var q = hits[i][j];
          rects.push([Math.min(q[0], q[4]) - b[0], Math.min(q[1], q[3]) - b[1], Math.max(q[2], q[6]) - b[0], Math.max(q[5], q[7]) - b[1]]);
        }
      }
      return { page: p, hits: rects };
    }
  }
  return { page: -1 };
}

// An EPUB's cover picture, as its package file names it (EPUB 3: the item
// with properties="cover-image"; EPUB 2: <meta name="cover"> naming one),
// or null.
function attr(tag, name) {
  var m = new RegExp("\\b" + name + "\\s*=\\s*[\"']([^\"']*)[\"']").exec(tag);
  return m ? m[1] : null;
}

function epubCover(path) {
  var a = new Archive(path);
  var container = a.readEntry("META-INF/container.xml").asString();
  var opfPath = attr(/<rootfile\b[^>]*>/.exec(container)[0], "full-path");
  var opf = a.readEntry(opfPath).asString();
  var items = opf.match(/<item\b[^>]*>/g) || [];
  var href = null, i;
  for (i = 0; i < items.length && !href; i++)
    if (/cover-image/.test(attr(items[i], "properties") || "")) href = attr(items[i], "href");
  if (!href) {
    var metas = opf.match(/<meta\b[^>]*>/g) || [];
    var id = null;
    for (i = 0; i < metas.length && !id; i++) if (attr(metas[i], "name") == "cover") id = attr(metas[i], "content");
    for (i = 0; i < items.length && id && !href; i++) if (attr(items[i], "id") == id && /image/.test(attr(items[i], "media-type") || "")) href = attr(items[i], "href");
  }
  if (!href) return null;
  var parts = (opfPath.replace(/[^\/]*$/, "") + decodeURIComponent(href)).split("/"), out = [];
  for (i = 0; i < parts.length; i++) {
    if (parts[i] == "..") out.pop();
    else if (parts[i] != "." && parts[i] != "") out.push(parts[i]);
  }
  return new Image(a.readEntry(out.join("/")));
}

function cover(r) {
  var d = Document.openDocument(r.path);
  var out = { path: r.path, title: meta(d, "info:Title"), author: meta(d, "info:Author") };
  // (the first page only: counting them would lay out the whole book)
  if (d.isReflowable()) d.layout(300, 450, 11);
  var page = null;
  try { page = d.loadPage(0); } catch (e) {}
  var img = null;
  if (r.cover && /\.epub$/i.test(r.path)) { try { img = epubCover(r.path); } catch (e) {} }
  if (img) {
    var iw = r.w, ih = Math.max(1, Math.min(Math.round(r.w * img.getHeight() / Math.max(img.getWidth(), 1)), r.w * 2));
    var pix = new Pixmap(ColorSpace.DeviceRGB, [0, 0, iw, ih], false);
    pix.clear(255);
    var dev = new DrawDevice(Matrix.identity, pix);
    dev.fillImage(img, [iw, 0, 0, ih, 0, 0], 1);
    dev.close();
    pix.saveAsPNM(r.cover);
  } else if (r.cover && page) {
    var b = page.getBounds();
    var s = r.w / (b[2] - b[0]);
    var w = Math.max(1, Math.round((b[2] - b[0]) * s)), h = Math.max(1, Math.min(Math.round((b[3] - b[1]) * s), Math.round(r.w * 2)));
    draw(page, Matrix.concat(Matrix.translate(-b[0], -b[1]), Matrix.scale(s, s)), w, h).saveAsPNM(r.cover);
  }
  return out;
}

function handle(r) {
  if (r.op == "open") {
    doc = Document.openDocument(r.path);
    reflow = doc.isReflowable();
    var pages = lay(r);
    var b = pages > 0 ? doc.loadPage(0).getBounds() : [0, 0, 612, 792];
    var ol = null;
    try { ol = doc.loadOutline(); } catch (e) {}
    return { pages: pages, reflow: reflow, title: meta(doc, "info:Title"), author: meta(doc, "info:Author"),
             size: [b[2] - b[0], b[3] - b[1]], outline: ol ? outline(ol, 0, []) : [] };
  }
  if (r.op == "meta") {
    try { return cover(r); } catch (e) { return { path: r.path, error: String(e) }; }
  }
  if (!doc) return { error: "no document open" };
  if (r.op == "layout") return { pages: lay(r) };
  if (r.op == "render") return render(r);
  if (r.op == "find") return find(r);
  return { error: "unknown request " + r.op };
}

for (;;) {
  var line;
  try { line = readline(); } catch (e) { break; }
  if (line == null) break;
  if (line == "") continue;
  try {
    answer(handle(JSON.parse(line)));
  } catch (e) {
    answer({ error: String(e) });
  }
  gc();
}
