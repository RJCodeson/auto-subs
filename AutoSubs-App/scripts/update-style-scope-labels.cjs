const fs = require('fs');
const labels = {
  en: ['Selected caption', 'Captions on this track', 'All transcript captions', 'Copy selected style'],
  de: ['Ausgewählte Caption', 'Captions dieser Spur', 'Alle Transkript-Captions', 'Auswahlstil kopieren'],
  es: ['Subtítulo seleccionado', 'Subtítulos de esta pista', 'Todos los del texto', 'Copiar estilo elegido'],
  fr: ['Sous-titre sélectionné', 'Sous-titres de la piste', 'Tous ceux du transcript', 'Copier le style choisi'],
  ja: ['選択した字幕', 'このトラックの字幕', '文字起こしの全字幕', '選択したスタイルをコピー'],
  ko: ['선택한 자막', '이 트랙의 자막', '전체 대본 자막', '선택한 스타일 복사'],
  ru: ['Выбранный титр', 'Титры этой дорожки', 'Все титры расшифровки', 'Копировать стиль'],
  zh: ['所选字幕', '此轨道的字幕', '此转录的全部字幕', '复制所选字幕样式'],
};
for (const [lang, [scopeCurrent, scopeTrack, scopeAll, sourceCurrent]] of Object.entries(labels)) {
  const file = `src/i18n/locales/${lang}/translation.json`;
  const doc = JSON.parse(fs.readFileSync(file, 'utf8'));
  Object.assign(doc.captions.batchStyle ||= {}, {scopeCurrent, scopeTrack, scopeAll, sourceCurrent});
  for (const value of [scopeCurrent, scopeTrack, scopeAll, sourceCurrent]) {
    if (value.length > 25) throw new Error(`Label too long: ${lang}: ${value}`);
  }
  fs.writeFileSync(file, JSON.stringify(doc, null, 2) + '\n');
}
