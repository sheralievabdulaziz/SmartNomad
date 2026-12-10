from app.api import auth, health, routes

ROUTERS = [health.router, auth.router, routes.router]
