Rails.application.config.x.returns.window_days        = ENV.fetch("RETURN_WINDOW_DAYS", "7").to_i
Rails.application.config.x.returns.ship_back_days     = ENV.fetch("RETURN_SHIP_BACK_DAYS", "7").to_i
Rails.application.config.x.returns.auto_complete_days = ENV.fetch("AUTO_COMPLETE_DAYS", "7").to_i
