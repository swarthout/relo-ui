# Built-in Image

`Image` is a native, lifecycle-owned primitive. It works without registering a component
or installing an image library:

```xml
<Column class="gap-3">
  <Image source="https://example.com/photos/courtyard-v2.png"
         label="A leafy hotel courtyard" fit="cover"
         class="h-48 rounded-xl" />
  <Text text="A quiet place to start the day." />
</Column>
```

`source` is a string and may use `bind-source`. `fit="cover"` crops to the assigned box;
`fit="contain"` (the default) preserves the whole image. Supply `label` for meaningful
images; an unlabeled image is decorative and excluded from accessibility reading order.
Normal rounded corners, padding and flex item dimensions apply.

Reserve space with `h-*`/`w-*` inside a Row or Column. Without explicit dimensions the
intrinsic fallback is 96 × 160dp. Download completion never changes intrinsic measurement,
so loading does not move surrounding content. Before completion a neutral native placeholder
is drawn; a failed image displays an unavailable-image glyph in the same footprint. Failure
is local to the image and does not replace the screen or report sensitive URLs to logs.

## Loading policy

The default loader supports HTTP and HTTPS, subject to the host app's Android network
security configuration. The host declares `android.permission.INTERNET`. Cleartext requests
are accepted only where the host permits them; HTTPS redirects cannot downgrade to HTTP.
There is no default file/content URI access, authentication API, SVG decoding, disk cache,
or animated-image playback. BitmapFactory displays the first decoded frame of supported
raster formats. EXIF orientation transformations are not implemented by this minimal loader;
use normalized images or a host integration for camera originals.

Defaults: 5-second connect/read timeouts, at most three redirects, 8MiB compressed response
limit, source dimensions at most 32,768 per axis and 64 million pixels, target dimensions
capped at 2,048, and sampled decoding bounded to approximately four million pixels. Four
shared workers bound HTTP concurrency. Cancellation interrupts work and disconnects the
active response. A 16MiB memory LRU stores decoded bitmaps by URL and target dimensions.
Eviction drops references; it never recycles bitmaps still displayed by a View.

Use versioned public image URLs. The memory cache does not implement HTTP freshness or
account partitioning. `DefaultImageLoader.shared.clearMemoryCache()` releases cached
references; hosts requiring authenticated images, headers, disk caching, orientation or
account-specific policies should supply their established image stack instead.

## Host integration

Set the loader on the **RemoteView**, before attaching the session:

```kotlin
remoteView.imageLoader = RemoteImageLoader { applicationContext, request ->
    imageRepository.loadBitmap(
        applicationContext,
        request.source,
        request.width,
        request.height,
    )
}
```

Here `imageRepository` is a host-owned suspend API. Implementations return a Bitmap,
cooperate with coroutine cancellation, treat returned bitmaps as read-only, and must not recycle a bitmap while a
consumer can still display it. The loader receives application Context and requested
pixel dimensions; it never receives the target ImageView or Activity. This makes it
possible for Relo to reject late results even if a host loader ignores cancellation.
A host's loader object should likewise avoid capturing an Activity.

The former `RemoteSession.setImageResolver((String, ImageView) -> Unit)` development API
was removed: a direct target callback cannot provide reliable cancellation or stale-result
protection. Migrate it to `RemoteView.imageLoader`. No image objects or resolver registrations
are retained in logical sessions.

## Ownership and lifecycle

- One materialized Image owns one request. Loading waits for attachment and nonzero layout.
- Changing source, loader or target size cancels the old request and clears old pixels.
  Generation checks prevent late completions from replacing a newer image.
- Hidden ancestors, window detachment and lifecycle STOP cancel loading and clear the target.
  Visibility/START resumes loading through the cache. A failed URL is not retried on every
  unrelated data patch; the next visibility/lifecycle cycle can retry it.
- RecyclerView detachment cancels loading; recycling/removal releases the target's scope.
- `RemoteView.detach()`, owner destruction and `RemoteSession.close()` release active
  attachments. A retained Fragment session does not retain the old Fragment's image targets.
- Shared cache entries can outlive screens within their memory budget. A bitmap is released
  to garbage collection once neither the cache nor a displayed image references it.

## Examples and checks

The Python backend serves checked-in PNG placeholders under `/images/` from an explicit
filename allowlist. Editable SVG sources live beside the PNGs in `backend/app/static/images`;
PNG generation is a development step (`rsvg-convert input.svg -o output.png`), not a server
runtime dependency. Product, feed, hotel and structured chat examples use those actual HTTP
images. They require no external image service or API key.

`ImageLifecycleTest` covers replacement races, cancellation-resistant loaders, stop/resume,
hiding/removal, detach/reattach, close, local failures and list virtualization/recycling.
`ImageLoaderTest` uses local HTTP sockets to test decoding/downsampling, cache ownership,
malformed/oversized responses, redirects, unsupported schemes and cancellation disconnects.
The screenshot walkthrough also exercises the image-bearing example screens.
