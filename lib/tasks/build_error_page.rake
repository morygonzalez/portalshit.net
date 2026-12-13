# frozen_string_literal: true

require 'active_support/core_ext/file/atomic'
require 'digest'

namespace :assets do
  desc 'Build the static 404 page and its stylesheet'
  task :build_404 do
    public_dir = Lokka::App.public_folder
    theme_path = '/theme/portalshit'
    style_source = File.join(public_dir, theme_path, 'style.scss')
    css = SassC::Engine.new(File.read(style_source), filename: style_source, style: :compressed).render

    stylesheet = "#{theme_path}/404.css"
    version = Digest::SHA256.hexdigest(css)
    html = Lokka::App.new!.render_static_not_found(stylesheet: "#{stylesheet}?#{version}")

    File.atomic_write(File.join(public_dir, stylesheet)) { |file| file.write(css) }
    File.atomic_write(File.join(public_dir, '404.html')) { |file| file.write(html) }
  end
end
