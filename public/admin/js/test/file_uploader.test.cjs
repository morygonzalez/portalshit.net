const assert = require('node:assert/strict');
const { test } = require('node:test');
const { default: FileUploader } = require('../src/FileUploader.js');
const { default: PhotoGalleryPicker } = require('../src/PhotoGalleryPicker.js');

const image = new File(['image'], 'photo.jpg', { type: 'image/jpeg' });

async function uploadAttachment(t, status) {
  const uploader = Object.create(FileUploader.prototype);
  uploader.editor = {
    querySelector: () => null,
    classList: { add() {}, remove() {} }
  };
  t.mock.method(console, 'error', () => {});
  globalThis.document = {
    querySelector: selector => selector === '.image-picker__status' ? status : null
  };
  t.after(() => { delete globalThis.document; });
  await uploader.uploadFiles([image]);
}

async function uploadGalleryPhoto(_t, status) {
  const picker = Object.create(PhotoGalleryPicker.prototype);
  picker.status = status;
  picker.sortSelect = { value: '' };
  await picker.collect([image]);
}

for (const [pathname, upload] of [
  ['/admin/attachments', uploadAttachment],
  ['/admin/photo_gallery/photos', uploadGalleryPhoto]
]) {
  for (const [format, createResponse, message] of [
    ['JSON', () => Response.json({ limit_mib: 10 }, { status: 413 }),
      'photo.jpgの容量が大きすぎます。1枚あたりの送信上限は 10 MiB です。'],
    ['HTML', () => new Response('<h1>Request Entity Too Large</h1>', { status: 413 }),
      'photo.jpgの容量が大きすぎます。']
  ]) {
    test(`${pathname} displays a ${format} 413 error`, async t => {
      const status = { textContent: '' };
      const fetch = t.mock.method(globalThis, 'fetch', createResponse);
      await upload(t, status);
      assert.equal(fetch.mock.callCount(), 1);
      const [url, options] = fetch.mock.calls[0].arguments;
      assert.equal(url, pathname);
      assert.equal(options.method, 'POST');
      assert.equal(options.body.get('file'), image);
      assert.equal(status.textContent, message);
    });
  }
}
