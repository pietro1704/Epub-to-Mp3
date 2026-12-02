// Keeps library entries (LibraryStore) and their stored bytes (book_files) in step.
export class LibraryBooks {
  constructor(files, library) {
    this.files = files
    this.library = library
  }

  /** Stores the bytes first so a full browser never leaves an entry without a file. */
  async importBook(file, { id, title, author }) {
    await this.files.write(id, file)
    return this.library.add({ id, title, author })
  }

  async open(id) {
    const file = await this.files.read(id)
    if (file) this.library.markOpened(id)
    return file
  }

  async remove(id) {
    await this.files.remove(id)
    this.library.remove(id)
  }

  async hasFile(id) { return (await this.files.ids()).includes(id) }

  /** Frees every stored file; entries stay so books can be added again. Returns the bytes freed. */
  async clearDownloads() {
    let freed = 0
    for (const id of await this.files.ids()) {
      freed += (await this.files.read(id))?.size ?? 0
    }
    await this.files.clear()
    return freed
  }
}
