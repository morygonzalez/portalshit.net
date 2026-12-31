import Quill from 'quill'
import FileUploader from './FileUploader'
import { sanitizeEditorHTML, serializeEditorHTML } from './editorHTML'

const Clipboard = Quill.import('modules/clipboard');

class SanitizedClipboard extends Clipboard {
  convert({ html, text }, formats) {
    return super.convert({ html: html && sanitizeEditorHTML(html), text }, formats);
  }

  onCopy(range) {
    const root = this.quill.root;
    const document = root.ownerDocument;
    const selection = document.getSelection();
    const fragment = document.createElement('div');
    if (selection?.rangeCount) {
      const selected = selection.getRangeAt(0);
      if (root.contains(selected.commonAncestorContainer)) {
        let content = selected.cloneContents();
        let ancestor = selected.commonAncestorContainer;
        if (ancestor.nodeType !== 1) ancestor = ancestor.parentElement;
        while (ancestor !== root) {
          const wrapper = ancestor.cloneNode(false);
          wrapper.append(content);
          content = wrapper;
          ancestor = ancestor.parentElement;
        }
        fragment.append(content);
      }
    }
    return { html: serializeEditorHTML(fragment), text: this.quill.getText(range) };
  }
}

Quill.register('modules/clipboard', SanitizedClipboard, true);

class FormObserver {
  constructor(textarea) {
    this.textarea = textarea;
    this.selected = document.querySelector('select[id$=_markup] option:checked').value;
    this.previousMarkup;
    this.setupEditor();
    this.initializeFields();
    this.observeFullscreen();
    this.matchActionButtonHeight();
    this.adjustTextareaHeight();
    window.addEventListener('resize', () => {
      this.matchActionButtonHeight();
      this.adjustTextareaHeight();
    });
    this.observeSubmit();
    this.observeMarkdownPaste();
    this.observePreview();
    this.observeFieldsChange();
    this.observeSummaryGenerator();
    this.observeTagGenerator();
  }

  setupEditor() {
    if (this.selected === 'html' || this.selected === '') {
      this.setupQuill();
    } else {
      this.setupTextarea();
    }
  }

  handleMarkupChange(event) {
    if (event.target.querySelector('option:checked').value === 'html') {
      this.setupQuill();
    } else {
      this.setupTextarea();
    }
  }

  async setupQuill() {
    const raw_body = document.querySelector('#editor textarea').value;
    const markup = this.previousMarkup;
    const preview_body = await this.getPreview({raw_body, markup});
    const previewTab = document.querySelector('ul.preview-edit');
    previewTab.style.display = 'none';
    this.toggleImagePicker(false);
    this.quill = new Quill('#editor', {
      modules: {
        toolbar:[
          [{ header: [3, 4, false] }],
          ['bold', 'link'],
          [{ list: 'ordered' }, { list: 'bullet' }],
          ['image', 'code-block']
        ]
      },
      theme: 'snow'
    });
    this.quill.clipboard.dangerouslyPasteHTML(preview_body);
    this.quill.getModule('toolbar').addHandler('image', () => {
      this.selectLocalImage();
    });
    this.adjustTextareaHeight();
  }

  setupTextarea() {
    const textarea = this.textarea;
    const previewTab = document.querySelector('ul.preview-edit');
    previewTab.style.display = 'block';
    this.toggleImagePicker(true);
    this.quill = Quill.find(document.querySelector('#editor'));
    if (this.quill) {
      const qlToolbar = document.querySelector('.ql-toolbar');
      const qlContainer = document.querySelector('.ql-container');
      const content = serializeEditorHTML(this.quill.root);
      textarea.value = content;
      qlContainer.remove();
      qlToolbar.remove();
      const editor = document.createElement('div');
      editor.setAttribute('id', 'editor');
      editor.appendChild(textarea);
      const controls = previewTab.parentNode;
      controls.parentNode.insertBefore(editor, controls.nextSibling);
    }
  }

  toggleImagePicker(visible) {
    document.querySelectorAll('.image-picker, .photo-gallery-picker').forEach((picker) => {
      // 表示側で block を入れると CSS の display: flex を壊すので、
      // インラインスタイルを外して CSS の値に戻す。
      picker.style.display = visible ? '' : 'none';
    });
  }

  observeFullscreen() {
    const button = document.querySelector('.editor-fullscreen-toggle');
    button.addEventListener('click', () => {
      const fullscreen = !document.querySelector('.field.body').classList.contains('is-fullscreen');
      const editRadio = document.querySelector('#preview-edit');
      if (fullscreen && !editRadio.checked) {
        editRadio.click();
      }
      this.setFullscreen(fullscreen);
      if (fullscreen) {
        const input = document.querySelector('#editor textarea, #editor .ql-editor');
        input.focus();
      }
    });
  }

  setFullscreen(fullscreen) {
    document.querySelector('.field.body').classList.toggle('is-fullscreen', fullscreen);
    document.body.classList.toggle('editor-fullscreen-active', fullscreen);
    const button = document.querySelector('.editor-fullscreen-toggle');
    button.textContent = fullscreen ? '戻る' : '全画面で編集';
    button.setAttribute('aria-pressed', String(fullscreen));
    if (!fullscreen) {
      this.adjustTextareaHeight();
    }
  }

  matchActionButtonHeight() {
    const form = document.querySelector('#entry');
    const submit = form.querySelector('input[type="submit"]');
    form.style.setProperty('--entry-submit-height', `${submit.getBoundingClientRect().height}px`);
  }

  adjustTextareaHeight() {
    const bodyField = document.querySelector('.field.body');
    if (window.innerWidth > 640 && bodyField.classList.contains('is-fullscreen')) {
      this.setFullscreen(false);
      return;
    }
    if (bodyField.classList.contains('is-fullscreen')) {
      return;
    }
    const editor = document.querySelector('#editor');
    if (window.innerWidth <= 640) {
      editor.style.removeProperty('height');
      return;
    }
    const attachments = document.querySelector('#form-main > .field.attachments');
    const attachmentStyle = window.getComputedStyle(attachments);
    const bodyStyle = window.getComputedStyle(editor.closest('.field.body'));
    const attachmentHeight = attachments.getBoundingClientRect().height
      + parseFloat(attachmentStyle.marginTop)
      + parseFloat(attachmentStyle.marginBottom)
      + parseFloat(bodyStyle.marginBottom);
    const editorTop = editor.getBoundingClientRect().top + window.scrollY;
    const newHeight = Math.max(200, window.innerHeight - editorTop - attachmentHeight - 16);
    editor.style.height = `${newHeight}px`;
  }

  selectLocalImage() {
    const editor = document.querySelector('#editor');
    const input = document.createElement('input');
    input.setAttribute('type', 'file');
    input.setAttribute('accept', 'image/*');
    input.click();

    // Listen upload local image and save to server
    input.onchange = () => {
      const file = input.files[0];
      // file type is only image.
      if (/^image\//.test(file.type)) {
        const uploader = new FileUploader(editor);
        uploader.upload(file).then((response) => {
          const range = this.quill.getSelection();
          this.quill.insertEmbed(range.index, 'image', response.url);
        });
      } else {
        console.warn('You could only upload images.');
      }
    };
  }

  observeSubmit() {
    const form = document.querySelector('#main form');
    form.onsubmit = () => {
      this.setupTextarea();
    }
  }

  observeMarkdownPaste() {
    this.textarea.addEventListener('paste', (event) => {
      const markup = document.querySelector('select[id$=_markup]').value;
      const title = document.querySelector('#post_title');
      if (!title || (markup !== 'redcarpet' && markup !== 'kramdown')) {
        return;
      }

      const clipboard = event.clipboardData;
      if (!clipboard || Array.from(clipboard.types).includes('Files') || this.textarea.selectionStart !== 0) {
        return;
      }

      const text = clipboard.getData('text/plain');
      const heading = text.match(/^#[ \t]+([^\r\n]+)(?:\r\n|\n|\r|$)/);
      if (!heading || !heading[1].trim()) {
        return;
      }

      event.preventDefault();
      title.value = heading[1].trim();
      title.dispatchEvent(new Event('input', { bubbles: true }));

      const body = text.slice(heading[0].length).replace(/^(?:[ \t]*(?:\r\n|\n|\r))+/, '');
      this.textarea.setRangeText(body, this.textarea.selectionStart, this.textarea.selectionEnd, 'end');
      this.textarea.dispatchEvent(new Event('input', { bubbles: true }));
    });
  }

  async getPreview({markup, raw_body}) {
    const ajaxData = new FormData();
    ajaxData.append('raw_body', raw_body);
    ajaxData.append('markup', markup);
    const request = await fetch('/admin/previews', {
      method: 'POST',
      body: ajaxData
    });
    const response = await request.json();
    return response.body;
  }

  observePreview() {
    let editor;
    const preview = document.querySelector('#preview');
    const markupSelect = document.querySelector('#post_markup, #page_markup');
    const previewRadio = document.querySelector('input[type="radio"][name="ipreview"][value="preview"]');
    const editRadio = document.querySelector('input[type="radio"][name="ipreview"][value="edit"]');
    markupSelect.addEventListener('change', (e) => {
      const selected = e.target.value;
      e.target.querySelectorAll('option').forEach((option) => {
        if (option.value == selected) {
          option.setAttribute('selected', 'selected');
        } else {
          this.previousMarkup = option.value;
          option.removeAttribute('selected');
        }
      })
    });
    editRadio.addEventListener('change', (e) => {
      editor = document.querySelector('#editor');
      e.srcElement.parentElement.classList.add('selected');
      previewRadio.parentElement.classList.remove('selected');
      preview.style.display = 'none';
      editor.style.display = 'block';
      preview.innerHTML = '';
      this.toggleImagePicker(true);
    });
    previewRadio.addEventListener('change', async (e) => {
      editor = document.querySelector('#editor');
      e.srcElement.parentElement.classList.add('selected');
      editRadio.parentElement.classList.remove('selected');
      const textarea = document.querySelector('#editor textarea');
      const raw_body = textarea.value;
      const markup = document.querySelector('#post_markup option:checked, #page_markup option:checked').value || 'redcarpet';
      const preview_body = await this.getPreview({markup, raw_body});
      const iframe = document.createElement('iframe');
      iframe.style.width = '100%';
      const darkMode = window.matchMedia('(prefers-color-scheme: dark)').matches;
      const previewThemeStyles = darkMode
        ? `
html, body {
  color-scheme: dark;
  background: #444;
  color: #CBCBCC;
}
a:link, a:visited {
  color: #728dd3;
}
a:hover {
  color: #f0d9e1;
}`
        : `
html, body {
  background: #eee;
  color: #222;
}`;
      const style = `<style>
img { max-width: 100%; }
img { height: auto; }
html, body {
  font-size: 16px;
  font-family: "Lucida Sans Unicode","Lucida Grande",Arial,Helvetica,"ヒラギノ角ゴ Pro W3",HiraKakuPro-W3,Osaka,sans-serif;
  word-wrap: break-word;
  margin: 0;
}
figure {
  margin: 0;
}
body > :first-child {
  margin-top: 0;
}
body > :last-child {
  margin-bottom: 0;
}
${previewThemeStyles}
</style>`;
      const resizeIframe = () => {
        iframe.style.height = iframe.contentWindow.document.body.scrollHeight + 'px';
      }
      iframe.addEventListener('load', resizeIframe, { once: true });
      iframe.srcdoc = `<!doctype html><html><head>
<link rel="stylesheet" href="/theme/portalshit/ogp.css">
${style}
</head><body id="content">${preview_body}</body></html>`;
      preview.appendChild(iframe);
      setTimeout(resizeIframe, 300);
      editor.style.display = 'none';
      preview.style.display = 'block';
      this.toggleImagePicker(false);
    });
  }

  initializeFields() {
    if (this.isNewEntry()) {
      return;
    }
    const fields = Array.from(document.querySelectorAll('div.field'));
    for (const field of fields) {
      const inputElement = field.querySelector('input[type="text"], textarea, input[type="datetime-local"], select option:checked');
      if (inputElement === null) {
        continue;
      }
      field.dataset.serialize = JSON.stringify(inputElement.value);
    }
  }

  observeFieldsChange() {
    if (this.isNewEntry()) {
      return;
    }
    const fields = Array.from(document.querySelectorAll('div.field'));
    for (const field of fields) {
      const inputElement = field.querySelector('input[type="text"], textarea, input[type="datetime-local"], select');
      if (inputElement === null) {
        continue;
      }
      inputElement.addEventListener('input', () => {
        if (field.dataset.serialize != JSON.stringify(inputElement.value)) {
          inputElement.dataset.changed = 'true';
          field.classList.add('edited');
        } else {
          inputElement.dataset.changed = 'false';
          field.classList.remove('edited');
        }
        this.showChangedWarning();
      })
    }
  }

  getCurrentBody() {
    const quill = Quill.find(document.querySelector('#editor'));
    return quill ? quill.getText() : this.textarea.value;
  }

  observeSummaryGenerator() {
    const checkbox = document.querySelector('input#post_generate_or_update_summary')
    checkbox.addEventListener('change', (event) => {
      const checked = event.target.checked;
      if (checked) {
        const title = document.querySelector('#post_title').value;
        const body = this.getCurrentBody();
        const formData = new FormData();
        formData.set('title', title);
        formData.set('body', body);
        fetch('/admin/summaries', {
          method: 'POST',
          body: formData
        }).
          then(response => {
            response.json()
              .then(data => {
                const summaryInput = document.querySelector('#post_summary');
                summaryInput.value = data.response.summary;
                summaryInput.dataset.changed = 'true';
                summaryInput.parentNode.classList.add('edited');
              })
              .catch(data => {
                console.error(data.response.summary);
              })
              .finally(() => {
                console.log('done');
              })
          })
      }
    })
  }

  observeTagGenerator() {
    const checkbox = document.querySelector('input#post_auto_generate_tags')
    checkbox.addEventListener('change', (event) => {
      const checked = event.target.checked;
      if (checked) {
        const title = document.querySelector('#post_title').value;
        const body = this.getCurrentBody();
        const tags = document.querySelector('#post_tag_collection').value;
        const formData = new FormData();
        formData.set('title', title);
        formData.set('body', body);
        formData.set('tags', tags);
        fetch('/admin/generated_tags', {
          method: 'POST',
          body: formData
        }).
          then(response => {
            response.json()
              .then(data => {
                const tagInput = document.querySelector('#post_tag_collection');
                tagInput.value = data.response.tags.join(", ");
                tagInput.dataset.changed = 'true';
                tagInput.parentNode.classList.add('edited');
              })
              .catch(data => {
                console.error(data.response.tags);
              })
              .finally(() => {
                console.log('done');
              })
          })
      }
    })
  }

  showChangedWarning() {
    const warning = document.querySelector('#warn');
    if (document.querySelectorAll('[data-changed="true"]').length > 0) {
      if (!warning.hasChildNodes()) {
        warning.style.display = 'block';
        const message = document.createElement('p');
        message.innerHTML = '未保存のフィールドがあります';
        warning.appendChild(message);
      }
    } else {
      warning.style.display = 'none';
      warning.removeChild(warning.children[0]);
    }
  }

  isNewEntry() {
    return document.querySelector('input[name="_method"][value="put"]') === null;
  }
}

export default FormObserver
