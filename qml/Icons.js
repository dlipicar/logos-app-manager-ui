.pragma library

// An app's icon as a view in Basecamp can show it. The backend sends a data:
// URL, which the view sandbox blocks; `images` (`Host` from `Logos.View 1.0`,
// or a test stub; null outside Basecamp) turns it into an image only this
// view's engine reads.
function shown(images, url) {
    if (!url) return ""
    if (images && typeof images.imageSource === "function") return images.imageSource(url)
    if (images && typeof images.sourceFor === "function") return images.sourceFor(url)
    return url
}

function release(images, source) {
    if (source && images && typeof images.releaseImage === "function")
        images.releaseImage(source)
}
