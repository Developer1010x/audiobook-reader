import 'package:audiobook_reader/models/book_language.dart';
import 'package:audiobook_reader/services/document/language_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  BookLanguage? detect(String s) => LanguageDetector.detect(s);

  test('English prose is English', () {
    expect(
        detect('It was the best of times, it was the worst of times, it was '
            'the age of wisdom, it was the age of foolishness, and the people '
            'of the town had nothing before them.'),
        BookLanguage.english);
  });

  test('Spanish, French, Italian and Portuguese are told apart', () {
    expect(
        detect('En un lugar de la Mancha, de cuyo nombre no quiero acordarme, '
            'no ha mucho tiempo que vivía un hidalgo de los de lanza en '
            'astillero, adarga antigua, rocín flaco y galgo corredor.'),
        BookLanguage.spanish);
    expect(
        detect('Longtemps, je me suis couché de bonne heure. Parfois, à peine '
            'ma bougie éteinte, mes yeux se fermaient si vite que je '
            'n\'avais pas le temps de me dire que je m\'endormais.'),
        BookLanguage.french);
    expect(
        detect('Nel mezzo del cammin di nostra vita mi ritrovai per una selva '
            'oscura, che la diritta via era smarrita. Ahi quanto a dir qual '
            'era è cosa dura questa selva selvaggia e aspra e forte.'),
        BookLanguage.italian);
    expect(
        detect('Uma noite destas, vindo da cidade para o Engenho Novo, '
            'encontrei no trem da Central um rapaz aqui do bairro, que eu '
            'conheço de vista e de chapéu. Cumprimentou-me, sentou-se ao pé '
            'de mim, falou da lua e dos ministros.'),
        BookLanguage.portuguese);
  });

  test('scripts decide Hindi, Japanese and Chinese', () {
    expect(
        detect('एक गाँव में एक किसान रहता था। वह बहुत मेहनती था और हर दिन '
            'सुबह जल्दी उठकर अपने खेत पर जाता था।'),
        BookLanguage.hindi);
    expect(
        detect('吾輩は猫である。名前はまだ無い。どこで生れたかとんと見当がつかぬ。'
            '何でも薄暗いじめじめした所でニャーニャー泣いていた事だけは記憶している。'),
        BookLanguage.japanese);
    expect(
        detect('我们的书房里有很多书，每天晚上父亲都会给我们读一个故事。'
            '那时候我们还小，听不懂所有的话，但是很喜欢听。'),
        BookLanguage.chinese);
  });

  test('a few foreign words in English do not change the language', () {
    expect(
        detect('The menu promised a café con leche and a croissant, but the '
            'waiter, who was in a hurry, brought them coffee and a roll, and '
            'they ate it at the window while the rain came down.'),
        BookLanguage.english);
  });

  test('too little text, or a language with no narrators, is unknown', () {
    expect(detect(''), isNull);
    expect(detect('Chapter 1'), isNull);
    expect(
        detect('Der Mensch ist frei geboren, und überall liegt er in Ketten. '
            'Mancher hält sich für den Herrn seiner Mitmenschen und ist '
            'trotzdem mehr Sklave als sie.'),
        isNull);
  });
}
