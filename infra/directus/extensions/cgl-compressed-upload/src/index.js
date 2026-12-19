import { defineInterface } from '@directus/extensions-sdk';
import InterfaceComponent from './interface.vue';

export default defineInterface({
  id: 'cgl-compressed-upload',
  name: 'Upload comprimido',
  icon: 'compress',
  description: 'Comprime a imagem no navegador antes de enviar ao Directus.',
  component: InterfaceComponent,
  types: ['uuid'],
  localTypes: ['file'],
  group: 'standard',
  options: [],
});
