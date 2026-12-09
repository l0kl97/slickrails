from shop.infra import db  # the deliberate violation: domain reaches into infra


def place(order):
    return db.save(order)
