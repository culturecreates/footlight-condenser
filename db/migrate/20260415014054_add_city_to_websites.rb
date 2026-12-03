class AddCityToWebsites < ActiveRecord::Migration[8.0]
  def change
    add_column :websites, :city, :string unless column_exists?(:websites, :city)
  end
end
