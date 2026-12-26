// mongosh: дві книги по 30 розділів
const text = (s) => ({ type: 'text', text: s, version: 1, format: 0, detail: 0, mode: 'normal', style: '' })
const now = new Date()
for (const [slug, title] of [['knyha-a', 'Книга А'], ['knyha-b', 'Книга Б']]) {
  const _id = new ObjectId()
  db.books.insertOne({ _id, slug, title, chapterCount: 30, origin: 'translation', status: 'ongoing', createdAt: now, updatedAt: now })
  for (let i = 1; i <= 30; i++) db.bookchapters.insertOne({ book: _id, title: 'Розділ ' + i, _bookChapters_chapters_order: 'a' + String(i).padStart(3, '0'), createdAt: now, updatedAt: now,
    content: { root: { type: 'root', version: 1, format: '', indent: 0, direction: 'ltr', children: Array.from({ length: 40 }, (_, p) => ({ type: 'paragraph', version: 1, format: '', indent: 0, direction: 'ltr', children: [text(title + ', розділ ' + i + ', абзац ' + (p + 1) + '. Тестовий текст, достатньо довгий, щоб зайняти кілька рядків на екрані.')] })) } } })
}
print('книг', db.books.countDocuments(), 'розділів', db.bookchapters.countDocuments())
