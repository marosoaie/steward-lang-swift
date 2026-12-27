struct Source {
    var path: String
    var text: String
    var bytes: Int { text.utf8.count }
}
