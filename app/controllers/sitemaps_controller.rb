# frozen_string_literal: true

class SitemapsController < ApplicationController
  def index
    @website = Website.find_by(seedurl: params[:seedurl]) if params[:seedurl].present? && params[:seedurl] != "all"
    @websites = Website.order(:name, :id)
  end
end
