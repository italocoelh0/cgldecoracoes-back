<template>
  <div class="cgl-upload" :class="{ 'is-disabled': disabled }" @dragover.prevent @drop.prevent="onDrop">
    <div v-if="previewUrl" class="preview">
      <img :src="previewUrl" alt="" />
    </div>

    <div class="actions">
      <v-button :disabled="disabled || busy" @click="openPicker">
        {{ value ? 'Substituir imagem' : 'Enviar imagem' }}
      </v-button>
      <button v-if="value" type="button" class="remove" :disabled="disabled || busy" @click="clear">
        Remover
      </button>
      <span v-if="busy" class="status">{{ status }}</span>
    </div>

    <input
      ref="inputEl"
      class="hidden"
      type="file"
      accept="image/jpeg,image/png,image/webp,image/avif,image/heic,image/heif"
      @change="onPick"
    />

    <p class="hint">JPEG/PNG/WebP são comprimidos aqui antes do envio (máx. 2560 px). HEIC é convertido no servidor.</p>
    <p v-if="info" class="info">{{ info }}</p>
    <p v-if="error" class="error">{{ error }}</p>
  </div>
</template>

<script setup>
import { computed, ref } from 'vue';
import { useApi } from '@directus/extensions-sdk';

const MAX_EDGE = 2560;
const KEEP_UNDER = 500 * 1024;

const props = defineProps({
  value: { type: String, default: null },
  disabled: { type: Boolean, default: false },
  field: { type: Object, default: undefined },
  collection: { type: String, default: undefined },
});
const emit = defineEmits(['input']);

const api = useApi();
const inputEl = ref(null);
const busy = ref(false);
const status = ref('');
const error = ref('');
const info = ref('');
const cache = ref(Date.now());

const previewUrl = computed(() => (props.value ? `/assets/${props.value}?cache=${cache.value}` : null));

function openPicker() {
  inputEl.value?.click();
}

async function onPick(event) {
  const file = event.target.files?.[0];
  event.target.value = '';
  if (file) await handleFile(file);
}

async function onDrop(event) {
  if (props.disabled || busy.value) return;
  const file = event.dataTransfer?.files?.[0];
  if (file) await handleFile(file);
}

async function handleFile(file) {
  error.value = '';
  info.value = '';
  if (!file.type.startsWith('image/')) {
    error.value = 'Envie um arquivo de imagem.';
    return;
  }

  busy.value = true;
  try {
    status.value = 'Comprimindo…';
    const compressed = await compress(file);
    status.value = 'Enviando…';
    const form = new FormData();
    form.append('file', compressed, compressed.name);
    const response = await api.post('/files', form);
    emit('input', response.data.data.id);
    info.value = `${formatBytes(file.size)} → ${formatBytes(compressed.size)}`;
    cache.value = Date.now();
  } catch (err) {
    error.value = err?.response?.data?.errors?.[0]?.message || err?.message || 'Falha no upload.';
  } finally {
    busy.value = false;
    status.value = '';
  }
}

function clear() {
  emit('input', null);
  info.value = '';
  error.value = '';
}

async function compress(file) {
  if (!['image/jpeg', 'image/png', 'image/webp'].includes(file.type)) return file;

  let bitmap;
  try {
    bitmap = await createImageBitmap(file);
  } catch {
    return file;
  }

  const scale = Math.min(1, MAX_EDGE / Math.max(bitmap.width, bitmap.height));
  if (scale === 1 && file.size <= KEEP_UNDER) {
    bitmap.close?.();
    return file;
  }

  const canvas = document.createElement('canvas');
  canvas.width = Math.max(1, Math.round(bitmap.width * scale));
  canvas.height = Math.max(1, Math.round(bitmap.height * scale));
  canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height);
  bitmap.close?.();

  const type = file.type === 'image/png' ? 'image/png' : 'image/webp';
  const blob = await new Promise((resolve) => canvas.toBlob(resolve, type, type === 'image/webp' ? 0.82 : undefined));
  if (!blob || (blob.size >= file.size && scale === 1)) return file;

  const base = file.name.replace(/\.[^.]+$/, '');
  return new File([blob], `${base}${type === 'image/png' ? '.png' : '.webp'}`, { type });
}

function formatBytes(bytes) {
  if (!bytes) return '0 B';
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(0)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}
</script>

<style scoped>
.cgl-upload { display: flex; flex-direction: column; gap: 8px; padding: 12px; border: 1px dashed var(--theme--border-color); border-radius: var(--theme--border-radius); }
.cgl-upload.is-disabled { opacity: 0.6; }
.preview img { max-width: 100%; max-height: 180px; border-radius: var(--theme--border-radius); object-fit: contain; display: block; }
.actions { display: flex; align-items: center; gap: 10px; }
.remove { background: none; border: none; color: var(--theme--danger); cursor: pointer; font: inherit; padding: 0; }
.remove:disabled { cursor: default; opacity: 0.5; }
.hidden { display: none; }
.hint { margin: 0; color: var(--theme--foreground-subdued); font-size: 12px; }
.status { color: var(--theme--foreground-subdued); font-size: 12px; }
.info { margin: 0; color: var(--theme--success); font-size: 12px; }
.error { margin: 0; color: var(--theme--danger); font-size: 12px; }
</style>
