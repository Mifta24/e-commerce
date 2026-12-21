require "sidekiq/web"
require "sidekiq/cron/web"

Rails.application.routes.draw do
  # Sidekiq Web UI (/sidekiq) shows every job in the queue, including its arguments (order ids, etc.).
  # So it must only be reachable by admins.
  mount Sidekiq::Web => "/sidekiq", constraints: AdminConstraint

  resources :favorites, only: %i[index create destroy]
  resource :cart, only: :show
  resources :cart_items, only: %i[create update destroy]
  resources :addresses
  resource :session
  resources :passwords, param: :token
  resources :categories, only: %i[index show]
  resources :orders, only: %i[index show new create] do
    member do
      patch :cancel
      patch :receive
    end
   resource :return_request, only: %i[new create] do
      patch :cancel
      patch :ship_back
    end
    resources :payments, only: :create
    get "payments/:payment_id/proof", to: "order_attachments#payment_proof", as: :payment_proof
    get "return_requests/:return_request_id/photos/:id", to: "order_attachments#return_photo", as: :return_photo
    resource :online_payment, only: :create
    resource :invoice, only: :show
    # PATCH /orders/:order_id/refunds/:refund_id/account: the customer says where a manual refund goes
    resources :refunds, only: [] do
      resource :account, only: :update, controller: "refund_accounts"
    end
  end
  resource :profile, only: %i[show edit update]

  resource :conversation, only: :show do
    resources :messages, only: :create
  end
  resources :message_photos, only: :show

  resource :password_change, only: %i[edit update]

  resources :notifications, only: %i[index destroy] do
    member     { patch :read }       # PATCH /notifications/:id/read  -> read_notification_path(n)
    collection do
      patch  :read_all      # PATCH  /notifications/read_all     -> read_all_notifications_path
      delete :destroy_read  # DELETE /notifications/destroy_read -> destroy_read_notifications_path
    end
  end

  resource :push_subscription, only: %i[create destroy]


  resource :notification_settings, only: %i[show update]

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  resources :products, only: %i[index show] do
      get "images/:id/:size", to: "catalog_images#product_image", as: :image
      get "ratings/:rating_id/photos/:id/:size", to: "catalog_images#rating_photo", as: :rating_photo
      # Adds the route for creating comments on a product
      resources :comments, only: :create
      resource :rating, only: %i[create update]
  end

  resources :comments, only: [] do
    resources :reports, only: :create, controller: "comment_reports"
  end
    resource :registration, only: %i[new create]

  # Callback from the payment gateway (POST /webhooks/payments). Secured by a signature, not by login.
  namespace :webhooks do
    resources :payments, only: :create
  end

  # Fake payment gateway (for learning only): never mounted in production.
  if Rails.configuration.x.gateway.provider == :fake && !Rails.env.production?
    namespace :fake_gateway do
      resources :charges, only: %i[show update], param: :external_id do
        member do
          post :resend          # send a callback again (duplicate / out-of-order testing)
          patch :refund_outcome # choose whether later refunds of this charge succeed or fail
        end
      end
    end
  end


  # Admin pages: all URLs start with /admin and use controllers in app/controllers/admin/
  namespace :admin do
    root "dashboard#show"
    resources :categories, except: :show  # all routes except show, because admins do not need a category detail page
    resources :products, except: :show  # all routes except show, because admins do not need a product detail page
    resources :customers, only: %i[index show] do
      member do
        patch :unmute
      end
    end
    resources :refunds, only: [] do
      member do
        patch :complete
        post :retry
      end
    end
    resources :comments, only: :index do
      member do
        patch :hide
        patch :restore
        patch :dismiss_reports
        patch :mute_author
      end
    end
    resources :comment_reports, only: :index
    resources :audit_logs, only: :index # read-only on purpose: no edit, no delete
    resources :ratings, only: :index do
      member do
        patch :hide
        patch :restore
      end
    end

    # admin chat inbox: view conversations and reply
    resources :conversations, only: %i[index show] do
      resources :messages, only: :create
    end
    resources :orders, only: %i[index show] do
      member do # member block adds routes that need an order ID
        patch :ship
        patch :complete
        patch :cancel
        patch :deliver
      end
    end

    resources :payments, only: [] do
      member do
        patch :confirm
        patch :reject
      end
    end

     resources :return_requests, only: :index do
       member do
          patch :approve
          patch :reject
          patch :accept
          patch :reject_item
          patch :not_received
        end
      end
  end

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  root "home#index"
end
