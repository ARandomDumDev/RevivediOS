"""JSON endpoints for the iOS app. Login, CSRF and the login check in app.py still apply."""
from flask import request, session

def register(core):
    app, q, is_admin = core["app"], core["q"], core["is_admin"]

    @app.route("/api/m/me")
    def m_me():
        session.permanent = True  # lets the phone keep the login cookie between launches
        return {"csrf": session["csrf"], "admin": is_admin()}

    @app.route("/api/m/characters")
    def m_characters():
        s = f"%{request.args.get('s', '')}%"
        return list(q("SELECT id, name, tagline, tag, image FROM characters WHERE (public OR owner=%s OR %s) "
                      "AND (name LIKE %s OR tagline LIKE %s) ORDER BY id DESC LIMIT 100",
                      session["uid"], int(is_admin()), s, s))
