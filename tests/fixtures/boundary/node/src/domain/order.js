import { save } from '../infra/db.js'; // the deliberate violation: domain reaches into infra

export const place = (order) => save(order);
