defmodule ThreadMapWeb.PageController do
  use ThreadMapWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
