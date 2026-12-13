/// How to draw a diagram so the app can show it.
///
/// The in-app renderer understands a small subset of Mermaid, not the whole
/// language. A model left to itself writes `graph`, `subgraph`, styling and
/// sequence diagrams, all of which would arrive as an unreadable code block —
/// so the subset is spelled out, with an example, every time.
const mermaidRules = 'Diagram rules — follow exactly, or the diagram will not '
    'display:\n'
    '- Put the diagram in a fenced code block that opens with ```mermaid and '
    'closes with ```.\n'
    '- The first line is either flowchart TD (top to bottom) or flowchart LR '
    '(left to right). No other diagram type.\n'
    '- Each node is a short id (letters and digits only) followed by its shape: '
    'A[text] for a step or idea, B(text) for a start or end, C{text} for a '
    'question or decision.\n'
    '- Each edge is A --> B, or A -->|label| B when the link needs a word.\n'
    '- One node or edge per line. At most 10 nodes.\n'
    '- Node and label text: at most five words, with no brackets, braces, '
    'quotes, pipes or semicolons inside.\n'
    '- Nothing else: no subgraph, style, classDef, click, comments or icons.\n'
    'Example:\n'
    '```mermaid\n'
    'flowchart TD\n'
    '  A(Seed) --> B[Germination]\n'
    '  B --> C{Enough light?}\n'
    '  C -->|yes| D[Growth]\n'
    '  C -->|no| E[Wilting]\n'
    '```';

/// What the user wants the model to *do* with a passage.
///
/// The same chapter serves different purposes: skimming before a meeting,
/// studying for an exam, or preparing for an interview. One generic "summarise"
/// prompt serves none of them well, so each mode carries its own instruction and
/// its own output shape.
enum AiMode {
  /// Plain reading — the gist, fast.
  summary(
    label: 'Summary',
    description: 'The gist, in a few bullets',
    icon: 0xe8d2, // Icons.notes
    prompt: 'Summarise the following passage from a book in {n} short bullet '
        'points. Be concrete, keep the author\'s own terminology, and do not '
        'invent detail that is not in the passage.',
  ),

  /// Studying — explain it, do not just compress it.
  learning(
    label: 'Learning',
    description: 'Explain concepts simply, with examples',
    icon: 0xe80c, // Icons.school
    prompt: 'You are helping someone learn this material properly.\n'
        'For the passage below:\n'
        '1. State the core idea in two sentences, in plain language.\n'
        '2. Explain each key concept ({n} at most), defining any jargon the '
        'passage uses.\n'
        '3. Give one concrete example or analogy for the hardest concept.\n'
        '4. Note anything the passage assumes the reader already knows.\n'
        'Do not invent detail beyond the passage; if something is unclear in '
        'the text, say so.',
  ),

  /// Interview preparation — likely questions and strong answers.
  interview(
    label: 'Interview',
    description: 'Likely questions and strong answers',
    icon: 0xe7fd, // Icons.person
    prompt: 'You are preparing a candidate for a technical interview using the '
        'passage below.\n'
        'Produce {n} interview questions an interviewer could realistically ask '
        'on this material, ordered from foundational to advanced. For each:\n'
        '  Q: the question\n'
        '  A: a strong, concise answer grounded in the passage\n'
        'Favour questions that test understanding over recall. Base every '
        'answer on the passage; do not invent facts.',
  ),

  /// Active recall — self-test material.
  flashcards(
    label: 'Flashcards',
    description: 'Question/answer pairs for revision',
    icon: 0xe06e, // Icons.style
    prompt: 'Create {n} flashcards for active recall from the passage below.\n'
        'Format each as:\n'
        '  Front: a single specific question\n'
        '  Back: the answer in one or two sentences\n'
        'Each card must test exactly one fact or idea. Keep the author\'s '
        'terminology. Use only what is in the passage.',
  ),

  /// Key terms — a glossary for the passage.
  keyTerms(
    label: 'Key terms',
    description: 'Glossary of the terminology used',
    icon: 0xe8f9, // Icons.list_alt
    prompt: 'List the {n} most important technical terms in the passage below.\n'
        'For each: the term, then a one-line definition *as this passage uses '
        'it* — not a generic dictionary definition. If the passage does not '
        'define a term it uses, say "used but not defined here".',
  ),

  /// A learner looking at a slide or page they do not yet understand.
  explain(
    label: 'Explain',
    description: 'What it means, why it matters, with an example',
    icon: 0xe37c, // Icons.lightbulb_outline
    prompt: 'Explain the slide or page below to a learner meeting this '
        'material for the first time. Use these headings:\n'
        '**What it says** — the content in plain language, defining every '
        'term a newcomer would not know.\n'
        '**Why it matters** — what this makes possible or explains, and how '
        'it connects to the ideas around it.\n'
        '**Example** — one concrete, everyday example or analogy that makes '
        'the main idea click.\n'
        '**Diagram** — only when the material involves a process, sequence, '
        'cycle, hierarchy, cause and effect, or a decision: one diagram of it. '
        'Otherwise leave this heading out entirely; never force a diagram.\n'
        'Cover at most {n} key ideas. Slides are terse — expand each fragment '
        'into what the presenter would say, but do not add claims the material '
        'does not support.\n\n'
        '$mermaidRules',
  ),

  /// A teacher preparing to teach this slide or page.
  teach(
    label: 'Teach',
    description: 'Lesson outline, class question, misconceptions',
    icon: 0xf04d1, // Icons.co_present
    prompt: 'Help a teacher teach the slide or page below. Use these '
        'headings:\n'
        '**Lesson outline** — the order to present it in, {n} steps at most, '
        'each one line saying what to do or show.\n'
        '**Key points to stress** — what students must leave knowing.\n'
        '**Ask the class** — one question that checks understanding rather '
        'than recall, with the answer you are hoping for.\n'
        '**Common misconceptions** — what students typically get wrong here, '
        'and how to correct each.\n'
        '**Diagram** — one diagram for the board: the process, the hierarchy, '
        'or how the main ideas connect.\n'
        'Keep it practical and ready to use in class.\n\n'
        '$mermaidRules',
  );

  const AiMode({
    required this.label,
    required this.description,
    required this.icon,
    required this.prompt,
  });

  final String label;
  final String description;
  final int icon;
  final String prompt;

  /// Sensible item count per mode — five bullets is right for a summary, but
  /// five flashcards is thin and five interview questions is about right.
  int get defaultCount => switch (this) {
        AiMode.summary => 5,
        AiMode.learning => 4,
        AiMode.interview => 6,
        AiMode.flashcards => 8,
        AiMode.keyTerms => 8,
        AiMode.explain => 3,
        AiMode.teach => 5,
      };

  /// Explaining and teaching need more than the passage itself: an everyday
  /// example, a misconception, a diagram. The summary modes are held strictly
  /// to the text; these may add teaching material around it.
  bool get teaches => this == AiMode.explain || this == AiMode.teach;

  /// The full prompt sent to the model.
  String build(String text, {int? count}) {
    final instruction = prompt.replaceAll('{n}', '${count ?? defaultCount}');
    return '$instruction\n\n---\n\n$text';
  }
}
