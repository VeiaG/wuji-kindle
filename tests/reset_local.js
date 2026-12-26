// mongosh: прогрес і закладки ЛОКАЛЬНОЇ копії до початкового стану
db.readprogresses.deleteMany({}); db.bookmarks.deleteMany({})
const a = db.books.findOne({ slug: 'knyha-a' })._id, t = new Date(Date.now() - 86400000)
for (const [n, c] of [['reader', 12], ['other', 3], ['boss', 9]]) db.readprogresses.insertOne({ user: db.users.findOne({ nickname: n })._id, book: a, chapter: c, createdAt: t, updatedAt: t })
