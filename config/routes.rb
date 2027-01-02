Rails.application.routes.draw do
  # Avatars are uploaded through account settings; direct uploads are unused.
  post "/rails/active_storage/direct_uploads", to: ->(_env) { [ 404, {}, [] ] }

  get "up" => "rails/health#show", as: :rails_health_check
  root "homes#show"
  get "privacy", to: "legal#privacy", as: :privacy_policy
  get "terms", to: "legal#terms", as: :terms_of_service
  resource :search, only: :show, controller: "searches"
  resource :discovery, only: :show, controller: "discoveries", path: "discover"
  devise_for :users, controllers: { registrations: "users/registrations", sessions: "users/sessions", passwords: "users/passwords" }
  resource :account_withdrawal, only: %i[show destroy]
  namespace :account do
    resource :settings, only: %i[show update] do
      patch :password, on: :member, action: :update_password
      patch :avatar, on: :member, action: :update_avatar
      delete :avatar, on: :member, action: :destroy_avatar
    end
  end
  get "/account/relationships", to: "relationships#index", as: :account_relationships
  get "/account/content_history", to: "my_content_histories#show", as: :account_content_history
  resources :notifications, only: :index
  resources :announcements, only: %i[index show]
  get "/student_login", to: "student_sessions#new", as: :new_student_session
  get "/c/:student_login_token/login", to: "student_sessions#new", as: :public_student_login
  post "/c/:student_login_token/login", to: "student_sessions#create"
  delete "/student_logout", to: "student_sessions#destroy", as: :destroy_student_session

  resources :classroom_transfer_requests, only: [], module: :classrooms, controller: :transfer_requests do
    member do
      patch :accept
      patch :reject
      patch :cancel
    end
  end
  get "/student", to: "student_portal/profiles#show", as: :student_profile
  get "/student/pin/edit", to: "student_portal/profiles#edit", as: :edit_student_pin
  patch "/student/pin", to: "student_portal/profiles#update", as: :student_pin

  resources :classrooms, only: %i[index show new create edit update] do
    resource :my_content_history, only: :show, module: :classrooms
    get :content, on: :member
    scope module: :classrooms do
      resources :jjaeks, only: %i[show edit create update destroy] do
        resource :moderation, only: %i[new create], controller: "content_moderations"
        resources :comments, only: %i[index create update destroy] do
          resource :moderation, only: %i[new create], controller: "content_moderations"
        end
        resource :like, only: %i[create destroy]
      end
      resource :book_selection, only: %i[show create destroy], controller: :book_selections
      resource :book_search, only: :show, controller: :book_searches
      resources :books, only: :show do
        get :lookup, on: :collection
      end
      post "books/:book_id/jjaeks", to: "jjaeks#create", as: :book_jjaeks
      resources :student_bookshelf_entries, only: :destroy, controller: "student_bookshelf_placements" do
        patch :move, on: :member
        patch :bulk_move, on: :collection
        delete :bulk_destroy, on: :collection
        patch :reorder, on: :collection
      end
      resources :student_bookshelf_entries, only: %i[create update]
      resources :student_bookshelves, only: %i[create update destroy] do
        patch :reorder, on: :collection
      end
      get "students/:student_id/library", to: "student_libraries#show", as: :student_library
      get "students/:student_id/library/transfer", to: "student_libraries#transfer", as: :student_library_transfer
      get "teacher", to: "teacher_profiles#show", as: :teacher_profile
      post "teacher/jjaeks", to: "jjaeks#create", as: :teacher_profile_jjaeks, defaults: { recipient_profile: "teacher" }
      post "students/:student_id/jjaeks", to: "jjaeks#create", as: :student_profile_jjaeks,
           defaults: { recipient_profile: "student" }, constraints: { student_id: /[1-9][0-9]{0,18}/ }
    end
    resources :operations, only: %i[new create], module: :classrooms
    resource :operation_restoration_request, only: :create, module: :classrooms
    resource :transfer, only: %i[new create], module: :classrooms do
      post :search
    end
    resources :students, only: %i[index new create edit update destroy], module: :classrooms do
      get :bulk_edit, on: :collection
      patch :bulk_update, on: :collection
      patch :deactivate, on: :member
      get :reactivation, on: :member
      patch :reactivate, on: :member
    end
    get "students/:id", to: "classrooms/student_profiles#show", as: :student_profile
    resources :bulk_student_registrations, only: %i[new create], module: :classrooms
    resource :student_credentials, only: [], module: :classrooms do
      post :pin
      get :edit_pin
      patch :update_pin
      patch :reset_pin
      patch :reset_pins
      patch :unlock
      post :login_info
      post :qr_download
      patch :regenerate_token
      post :download
      post :print_cards
    end
  end
  namespace :admin do
    resources :classrooms, only: %i[index show] do
      get :content, on: :member
      resources :operations, only: %i[new create], controller: "classroom_operations"
      resource :transfer, only: %i[new create], controller: "/classrooms/transfers", defaults: { transfer_context: "admin" } do
        post :search
      end
      resources :operation_suspensions, only: %i[new create], controller: "classroom_operation_moderations",
                defaults: { operation: "suspend_operation" }
      resources :operation_restorations, only: %i[new create], controller: "classroom_operation_moderations",
                defaults: { operation: "restore_operation" }
    end
    resources :managed_announcements, path: :announcements, only: %i[index show new create edit update],
      controller: "/managed_announcements" do
      patch :publish, on: :member
      patch :withdraw, on: :member
    end
    resources :registration_invitations, only: %i[index create destroy] do
      post :resend, on: :member
    end
    resources :jjaeks, only: [] do
      resources :hides, only: %i[new create], controller: "jjaek_hides"
      resources :restorations, only: %i[new create], controller: "jjaek_restorations"
      resources :comments, only: [] do
        resources :hides, only: %i[new create], controller: "comment_hides"
        resources :restorations, only: %i[new create], controller: "comment_restorations"
      end
    end
    resources :users, only: %i[index show] do
      get :content, on: :member
      resources :account_suspensions, only: %i[new create], controller: "user_account_suspensions"
      resources :account_restorations, only: %i[new create], controller: "user_account_restorations"
      resources :teacher_qualification_changes, only: %i[new create]
    end
    resources :groups, only: %i[index show] do
      get :content, on: :member
      resources :approvals, only: %i[new create], controller: "group_approvals" do
        post :reject, on: :collection
      end
      resources :operation_suspensions, only: %i[new create], controller: "group_operation_suspensions"
      resources :operation_restorations, only: %i[new create], controller: "group_operation_restorations"
    end
    root "users#index"
  end
  namespace :groups do
    resource :membership_order, only: %i[show update]
  end
  resources :group_admin_transfer_requests, only: [], module: :groups, controller: :admin_transfer_requests do
    member do
      patch :accept
      patch :reject
      patch :cancel
    end
  end
  resources :groups, only: %i[index show new create edit update] do
    resources :announcements, only: %i[index show]
    resources :managed_announcements, only: %i[index show new create edit update] do
      patch :publish, on: :member
      patch :withdraw, on: :member
    end
    resources :images, only: :show, controller: "group_images"
    resource :my_content_history, only: :show
    get :manage, on: :member
    get :content, on: :member, to: "groups/contents#index"
    resources :members, only: :index, controller: "group_members"
    resources :closures, only: %i[new create], module: :groups
    resource :application_cancellation, only: :create, module: :groups
    resources :reactivation_requests, only: %i[new create], module: :groups do
      post :withdraw, on: :collection
    end
    resources :admin_transfers, only: %i[new create], module: :groups
    resources :admin_transfer_requests, only: %i[new create], module: :groups, controller: :internal_admin_transfers do
      collection do
        post :search
        get :confirm
      end
    end
    resources :group_memberships, only: %i[create update destroy] do
      post :invite, on: :collection
      patch :accept, on: :member
      delete :decline, on: :member
      delete :reject, on: :member
      delete :revoke, on: :member
      delete :remove, on: :member
      resources :activity_suspensions, only: %i[new create], module: :group_memberships
      resources :activity_restorations, only: %i[new create], module: :group_memberships
      resources :member_bans, only: %i[new create], module: :group_memberships
    end
    resources :group_member_bans, only: [] do
      resources :restorations, only: %i[new create], module: :group_member_bans
    end
    resources :jjaeks, only: %i[new create]
  end
  resource :book_search, only: :show, controller: "book_searches"
  resources :books, only: :show do
    resources :book_notes, only: %i[show create update destroy]
    resources :book_note_images, only: %i[create show]

    collection do
      get :lookup
    end
  end
  resources :bookshelf_entries, only: %i[create edit update destroy] do
    patch :move, on: :member
    patch :bulk_move, on: :collection
    delete :bulk_destroy, on: :collection
    patch :reorder, on: :collection
  end
  resources :bookshelves, only: %i[create update destroy] do
    patch :reorder, on: :collection
  end
  resources :jjaeks, only: %i[new show create edit update destroy] do
    resources :photos, only: :show, controller: "jjaek_photos"
    resources :group_hides, only: %i[new create], module: :jjaeks
    resources :group_restorations, only: %i[new create], module: :jjaeks
    resources :requotes, only: :index
    resources :comments, only: %i[index create update destroy] do
      resources :group_hides, only: %i[new create], module: :comments
      resources :group_restorations, only: %i[new create], module: :comments
    end
    resource :like, only: %i[create destroy]
  end
  resources :jjaek_books, only: %i[index create destroy]

  resources :users, only: :show do
    resource :avatar_image, only: :show, controller: "user_avatars"
    resource :library, only: :show, controller: "users/libraries" do
      get :transfer
    end
    resource :follow, only: %i[create destroy]
    resource :book_friendship, only: %i[create update destroy]
  end
end
