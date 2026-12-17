class ImageUploadCheck
  MAX_BYTES = 5.megabytes
  MAX_PIXELS = 16_000_000 # 16 megapixels

  LOADERS = {
    "image/jpeg" => :jpegload,
    "image/png" => :pngload,
    "image/webp" => :webpload,
}.freeze

  def self.error_for(upload)
    file = upload.tempfile
    return "maksimal 5 MB" if file.size > MAX_BYTES

    # Pick the decoder using the file contents.
    file.rewind
    mime_type = Marcel::MimeType.for(file)
    loader = LOADERS[mime_type]
    return "harus berformat JPG, PNG, atau WebP" unless loader

    image = Vips::Image.public_send(loader, file.path, access: :sequential, fail_on: :warning)
    return "Resolusi gambar terlalu besar (maksimal #{MAX_PIXELS / 1_000_000} MP)" if image.width * image.height > MAX_PIXELS

    # Force libvips to decode the pixels after checking the dimensions.
    image.avg
    nil
  rescue Vips::Error
    "Foto rusak atau tidak valid"
  ensure
    # Active Storage reads this file again when the upload is accepted.
    file.rewind
  end
end
