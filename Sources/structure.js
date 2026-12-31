// Reads, checks and changes one molecule for Structure.swift. Runs after openchemlib.js, without a browser.

const hasTooManyBonds = (m, atom) => m.getOccupiedValence(atom) > m.getMaxValence(atom);

/** The rings of a bond with the side they are on, seen from its first atom: 1 or -1. The largest ring is the first one. */
function ringSides(m, bond) {
  const [a, b] = [m.getBondAtom(0, bond), m.getBondAtom(1, bond)];
  const [x, y] = [m.getAtomX(a), m.getAtomY(a)], [u, v] = [m.getAtomX(b) - x, m.getAtomY(b) - y];
  return ringAtoms(m).filter((_, r) => m.getRingSet().isBondMember(r, bond)).map(ring => {
    const middle = get => ring.reduce((sum, atom) => sum + get(atom), 0) / ring.length;
    return { ring: ring.sort((a, b) => a - b), side: Math.sign(u * (middle(i => m.getAtomY(i)) - y) - v * (middle(i => m.getAtomX(i)) - x)) };
    // The library changes the order of the rings when a bond changes.
  }).sort((a, b) => b.ring.length - a.ring.length || a.ring[0] - b.ring[0] || a.ring.join().localeCompare(b.ring.join()));
}

/** Between two rings the second line can be in either. It is on side 1, so the order of the atoms tells in which. */
const isShared = sides => [1, -1].every(side => sides.some(other => other.side === side));

function flip(m, bond) {
  const [a, b] = [m.getBondAtom(0, bond), m.getBondAtom(1, bond)];
  m.setBondAtom(0, bond, b);
  m.setBondAtom(1, bond, a);
}

/** Puts the second lines between two rings into the first ring, for a molecule that was just read. */
function describeNew(m) {
  for (let i = 0; i < m.getAllBonds(); i++) {
    const sides = ringSides(m, i);
    if (m.getBondOrder(i) === 2 && isShared(sides) && sides[0].side < 0) flip(m, i);
  }
  return describe(m);
}

function describe(m) {
  m.ensureHelperArrays(Molecule.cHelperRings);
  if (!m.getAllAtoms()) return null;
  // Drawings are measured in bonds.
  const unit = m.getAllBonds() ? m.getAverageBondLength() : 1;
  const atoms = [];
  for (let i = 0; i < m.getAllAtoms(); i++) {
    const label = m.getAtomLabel(i), mass = m.getAtomMass(i), bonds = m.getOccupiedValence(i);
    atoms.push({
      x: m.getAtomX(i) / unit, y: m.getAtomY(i) / unit, charge: m.getAtomCharge(i), bonds, hydrogens: m.getImplicitHydrogens(i),
      label: (mass || '') + label,
      // Molecule.validate() also refuses good ions such as [NH4+].
      hasTooManyBonds: hasTooManyBonds(m, i),
    });
  }
  const bonds = [];
  for (let i = 0; i < m.getAllBonds(); i++) {
    const from = m.getBondAtom(0, i), to = m.getBondAtom(1, i), type = m.getBondType(i);
    const sides = ringSides(m, i);
    const side = isShared(sides) ? 1 : sides.find(({ side }) => side)?.side ?? 0;
    const wedge = type === Molecule.cBondTypeUp ? 1 : type === Molecule.cBondTypeDown ? -1 : 0;
    bonds.push({ from, to, order: m.getBondOrder(i), side, wedge });
  }
  return JSON.stringify({ atoms, bonds, smiles: m.toIsomericSmiles(), molfile: m.toMolfile() });
}

function readSmiles(smiles) {
  // A placeholder such as R would silently become carbon.
  if (smiles.includes('*')) return null;
  return describeNew(Molecule.fromSmiles(smiles));
}

/** The way round to the nearest multiple of 30 degrees. */
const offGrid = angle => angle - Math.round(angle / (Math.PI / 6)) * Math.PI / 6;

/** How far the most bonds that agree are from a multiple of 30 degrees. Null when none do, such as in a ring of five. */
function tilt(m) {
  const angles = [];
  for (let i = 0; i < m.getAllBonds(); i++) angles.push(offGrid(direction(m, m.getBondAtom(0, i), m.getBondAtom(1, i))));
  let best = [];
  for (const angle of angles) {
    const same = angles.map(other => offGrid(other - angle)).filter(other => Math.abs(other) < 0.02).map(other => other + angle);
    if (same.length > best.length) best = same;
  }
  if (best.length < Math.min(2, angles.length) || !best.length) return null;
  return offGrid(best.reduce((sum, angle) => sum + angle, 0) / best.length);
}

/** Turns a clean drawing the way the atoms were before. Atoms without an old place, at the end, are ignored. */
function turnLike(m, places, goal) {
  const middle = points => points.reduce((sum, p) => ({ x: sum.x + p.x / points.length, y: sum.y + p.y / points.length }), { x: 0, y: 0 });
  const now = places.map((_, i) => ({ x: m.getAtomX(i), y: m.getAtomY(i) }));
  const [a, b] = [middle(now), middle(places)];
  const fit = mirror => {
    let cos = 0, sin = 0;
    now.forEach((p, i) => {
      const x = mirror * (p.x - a.x), y = p.y - a.y, u = places[i].x - b.x, v = places[i].y - b.y;
      cos += x * u + y * v;
      sin += x * v - y * u;
    });
    return { mirror, angle: Math.atan2(sin, cos), size: Math.hypot(cos, sin) };
  };
  const [plain, mirrored] = [fit(1), fit(-1)];
  // Symmetrical molecules fit both ways.
  const best = mirrored.size > plain.size * 1.01 ? mirrored : plain;
  const turn = (mirror, angle) => {
    for (let i = 0; i < m.getAllAtoms(); i++) {
      const x = mirror * m.getAtomX(i), y = m.getAtomY(i);
      m.setAtomX(i, x * Math.cos(angle) - y * Math.sin(angle));
      m.setAtomY(i, x * Math.sin(angle) + y * Math.cos(angle));
    }
  };
  turn(best.mirror, best.angle);
  for (let i = 0; i < m.getAllBonds() && best.mirror < 0; i++) {
    // Seen from behind, up is down.
    const type = m.getBondType(i);
    if (type === Molecule.cBondTypeUp) m.setBondType(i, Molecule.cBondTypeDown);
    if (type === Molecule.cBondTypeDown) m.setBondType(i, Molecule.cBondTypeUp);
  }
  // Handwriting is never straight. The short way round, because the grid repeats every 30 degrees.
  const off = tilt(m);
  if (off !== null) turn(1, offGrid(goal - off));
}

/** Draws the molecule anew, turned as it was. Only the first atoms, as many as given, had a place. */
function redraw(m, count, isHandwriting = false) {
  // What the user turned stays turned.
  const goal = isHandwriting ? 0 : tilt(m) ?? 0;
  const places = [];
  for (let i = 0; i < count; i++) places.push({ x: m.getAtomX(i), y: m.getAtomY(i) });
  const shared = [];
  for (let i = 0; i < m.getAllBonds(); i++) {
    const sides = ringSides(m, i);
    if (m.getBondOrder(i) === 2 && isShared(sides)) shared.push([i, sides.find(({ side }) => side > 0).ring.join()]);
  }
  m.ensureHelperArrays(Molecule.cHelperParities);
  m.inventCoordinates();
  turnLike(m, places, goal);
  // The second lines stay in their rings.
  for (const [bond, ring] of shared) if (ringSides(m, bond).some(other => other.side < 0 && other.ring.join() === ring)) flip(m, bond);
}

/** Atoms and bonds as they were seen in the handwriting. */
function readDrawing(json) {
  const { atoms, bonds } = JSON.parse(json);
  const m = new Molecule(atoms.length, bonds.length), index = {};
  for (const { id, element, charge, x, y } of atoms) {
    const number = Molecule.getAtomicNoFromLabel(element);
    // Not an element, or a number that is used twice.
    if (number < 1 || number > 118 || id in index) return null;
    const atom = index[id] = m.addAtom(number);
    m.setAtomCharge(atom, charge);
    m.setAtomX(atom, x);
    m.setAtomY(atom, y);
  }
  for (const { from, to, order, wedge } of bonds) {
    if (!(from in index) || !(to in index) || from === to || ![1, 2, 3].includes(order)) return null;
    const type = order > 1 || !wedge ? bondTypes[order - 1] : wedge > 0 ? Molecule.cBondTypeUp : Molecule.cBondTypeDown;
    m.setBondType(m.addBond(index[from], index[to]), type);
  }
  m.ensureHelperArrays(Molecule.cHelperRings);
  // Something was misread. As it was drawn, the mistake is easier to find.
  if (!atoms.some((_, atom) => hasTooManyBonds(m, atom))) redraw(m, atoms.length, true);
  return describeNew(m);
}

const bondTypes = [Molecule.cBondTypeSingle, Molecule.cBondTypeDouble, Molecule.cBondTypeTriple];

/** The other ends of the bonds of an atom. */
function neighbors(m, atom) {
  const found = [];
  for (let i = 0; i < m.getAllBonds(); i++) {
    const ends = [m.getBondAtom(0, i), m.getBondAtom(1, i)];
    if (ends.includes(atom)) found.push(ends[0] === atom ? ends[1] : ends[0]);
  }
  return found;
}

const direction = (m, from, to) => Math.atan2(m.getAtomY(to) - m.getAtomY(from), m.getAtomX(to) - m.getAtomX(from));

/** The direction with the most room around an atom. */
function freeAngle(m, atom) {
  const angles = neighbors(m, atom).map(other => direction(m, atom, other)).sort((a, b) => a - b);
  if (!angles.length) return 0;
  if (angles.length === 1) return angles[0] + 2 * Math.PI / 3;
  let best = { gap: 0, angle: 0 };
  angles.forEach((angle, i) => {
    const gap = (i + 1 < angles.length ? angles[i + 1] : angles[0] + 2 * Math.PI) - angle;
    if (gap > best.gap) best = { gap, angle: angle + gap / 2 };
  });
  return best.angle;
}

/** Groups are SMILES that begin with the atom that gets the bond. The atoms that are there do not move. */
function attach(m, atom, group, angle) {
  // The first C stands for the atom that is there, so that the group gets the right angles.
  const added = Molecule.fromSmiles('C' + group), start = m.getAllAtoms();
  const [x, y] = [added.getAtomX(0), added.getAtomY(0)];
  const length = m.getAllBonds() ? m.getAverageBondLength() : 1;
  const scale = length / Math.hypot(added.getAtomX(1) - x, added.getAtomY(1) - y);
  const turn = angle - direction(added, 0, 1);
  const [cos, sin] = [scale * Math.cos(turn), scale * Math.sin(turn)];
  for (let i = 0; i < added.getAllAtoms(); i++) {
    const [u, v] = [added.getAtomX(i) - x, added.getAtomY(i) - y];
    added.setAtomX(i, m.getAtomX(atom) + u * cos - v * sin);
    added.setAtomY(i, m.getAtomY(atom) + u * sin + v * cos);
  }
  m.addMolecule(added);
  m.addBond(atom, start + 1);
  m.deleteAtom(start);
}

/** The atoms of every ring, in their order around it. Finds rings of up to 7 atoms. */
function ringAtoms(m) {
  m.ensureHelperArrays(Molecule.cHelperRings);
  const set = m.getRingSet();
  return Array.from({ length: set.getSize() }, (_, r) => Array.from(set.getRingAtoms(r)));
}

function rings(molfile) { return JSON.stringify(ringAtoms(Molecule.fromMolfile(molfile))); }

/** Adds or takes away carbons that only this ring has. False when no such carbon is without a group. */
function resizeRing(m, index, size) {
  const count = m.getAllAtoms();
  let ring = ringAtoms(m)[index];
  while (ring.length !== size) {
    const others = ringAtoms(m).filter(other => !(other.length === ring.length && other.every(atom => ring.includes(atom))));
    const bonds = ring.map((atom, i) => m.getBond(atom, ring[(i + 1) % ring.length]));
    if (ring.length < size) {
      const free = ring.map((atom, i) => i).filter(i => {
        const ends = [ring[i], ring[(i + 1) % ring.length]];
        return !others.some(other => ends.every(atom => other.includes(atom)));
      });
      if (!free.length) return false;
      const at = free.find(i => m.getBondOrder(bonds[i]) === 1) ?? free[0];
      const [a, b] = [ring[at], ring[(at + 1) % ring.length]], added = m.addAtom(6);
      m.setAtomX(added, (m.getAtomX(a) + m.getAtomX(b)) / 2);
      m.setAtomY(added, (m.getAtomY(a) + m.getAtomY(b)) / 2);
      m.deleteBond(bonds[at]);
      m.addBond(a, added);
      m.addBond(added, b);
      ring.splice(at + 1, 0, added);
    } else {
      const free = ring.map((atom, i) => i).filter(i =>
        m.getAtomicNo(ring[i]) === 6 && !m.getAtomCharge(ring[i]) && neighbors(m, ring[i]).length === 2);
      if (!free.length) return false;
      const isSingle = i => [bonds[i], bonds[(i + ring.length - 1) % ring.length]].every(bond => m.getBondOrder(bond) === 1);
      const at = free.find(isSingle) ?? free[0], gone = ring[at];
      const [a, b] = [ring[(at + ring.length - 1) % ring.length], ring[(at + 1) % ring.length]];
      m.addBond(a, b);
      m.deleteAtom(gone);
      ring = ring.filter(atom => atom !== gone).map(atom => atom - (atom > gone ? 1 : 0));
    }
  }
  redraw(m, Math.min(count, m.getAllAtoms()));
}

const changes = {
  element: (m, atom, symbol) => m.setAtomicNo(atom, Molecule.getAtomicNoFromLabel(symbol)),
  charge: (m, atom, by) => m.setAtomCharge(atom, m.getAtomCharge(atom) + by),
  attach: (m, atom, { group, element, angle }) => {
    attach(m, atom, group, angle);
    if (element) changes.element(m, m.getAllAtoms() - 1, element);
  },
  /** Takes the place of an atom at an end. Anywhere else the group is added. */
  group: (m, atom, group) => {
    const others = neighbors(m, atom);
    if (others.length !== 1) return attach(m, atom, group, freeAngle(m, atom));
    const angle = direction(m, others[0], atom);
    m.deleteAtom(atom);
    attach(m, others[0] - (others[0] > atom ? 1 : 0), group, angle);
  },
  connect: (m, atom, other) => {
    const bond = m.getBond(atom, other);
    if (bond < 0) m.addBond(atom, other);
    else changes.nextOrder(m, bond);
  },
  removeAtom: (m, atom) => m.deleteAtom(atom),
  /** Between two rings: single, double in the first ring, double in the other one. */
  nextOrder: (m, bond) => {
    const order = m.getBondOrder(bond), sides = ringSides(m, bond);
    if (!isShared(sides)) return void m.setBondType(bond, bondTypes[order % 3]);
    const isFirst = sides[0].side > 0;
    if (order === 2 ? isFirst : !isFirst) flip(m, bond);
    if (order !== 2 || !isFirst) m.setBondType(bond, bondTypes[order === 1 ? 1 : 0]);
  },
  removeBond: (m, bond) => m.deleteBond(bond),
  /** All at once. From the last one, because those after it move up. */
  erase: (m, _, { atoms, bonds }) => {
    const last = (a, b) => b - a;
    bonds.sort(last).forEach(bond => m.deleteBond(bond));
    atoms.sort(last).forEach(atom => m.deleteAtom(atom));
  },
  /** To the right. */
  turn: (m, _, degrees) => {
    const [cos, sin] = [Math.cos(degrees * Math.PI / 180), Math.sin(degrees * Math.PI / 180)];
    for (let i = 0; i < m.getAllAtoms(); i++) {
      const [x, y] = [m.getAtomX(i), m.getAtomY(i)];
      m.setAtomX(i, x * cos - y * sin);
      m.setAtomY(i, x * sin + y * cos);
    }
  },
  clean: m => redraw(m, m.getAllAtoms()),
  ring: resizeRing,
};

/** `sides` are those of the bonds, as described before. Older notes have some that the molfile does not tell. */
function change(molfile, name, index, value, sides = []) {
  const m = Molecule.fromMolfile(molfile);
  sides.forEach((side, bond) => { if (side < 0 && m.getBondOrder(bond) === 2 && isShared(ringSides(m, bond))) flip(m, bond); });
  return changes[name](m, index, value) === false ? null : describe(m);
}
