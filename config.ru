# frozen_string_literal: true

require './init'
require 'lokka/middleware/bad_request'

if Lokka::App.production?
  require 'lokka/middleware/page_profile'
  use Lokka::Middleware::HomepageProfile
  use Lokka::Middleware::PageProfile
  require 'lokka/middleware/exception_notifier'
  use Lokka::Middleware::ExceptionNotifier,
    ses: {
      to: 'morygonzalez@gmail.com',
      from: 'portal shit! <info@portalshit.net>',
      region: 'us-east-1'
    }
end

use Lokka::Middleware::BadRequest
run Lokka::App
