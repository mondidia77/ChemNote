// Reads, checks and changes one molecule for Structure.swift. Runs after openchemlib.js, without a browser.

function describe(m) {
  m.ensureHelperArrays(Molecule.cHelperRings);
  if (!m.getAllAtoms()) return null;
  const rings = m.getRingSet();
  // Drawings are measured in bonds.
  const unit = m.getAllBonds() ? m.getAverageBondLength() : 1;
  const atoms = [];
  for (let i = 0; i < m.getAllAtoms(); i++) {
    const label = m.getAtomLabel(i), mass = m.getAtomMass(i), bonds = m.getOccupiedValence(i);
    atoms.push({
      x: m.getAtomX(i) / unit, y: m.getAtomY(i) / unit, charge: m.getAtomCharge(i), bonds, hydrogens: m.getImplicitHydrogens(i),
      label: (mass || '') + label,
      // Molecule.validate() also refuses good ions such as [NH4+].
      hasTooManyBonds: bonds > m.getMaxValence(i),
    });
  }
  const bonds = [];
  for (let i = 0; i < m.getAllBonds(); i++) {
    const from = m.getBondAtom(0, i), to = m.getBondAtom(1, i), type = m.getBondType(i);
    const a = atoms[from], b = atoms[to];
    let side = 0;
    for (let r = 0; r < rings.getSize() && !side; r++) {
      if (!rings.isBondMember(r, i)) continue;
      const ring = rings.getRingAtoms(r).map(atom => atoms[atom]);
      const x = ring.reduce((sum, atom) => sum + atom.x, 0) / ring.length;
      const y = ring.reduce((sum, atom) => sum + atom.y, 0) / ring.length;
      side = Math.sign((b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x));
    }
    const wedge = type === Molecule.cBondTypeUp ? 1 : type === Molecule.cBondTypeDown ? -1 : 0;
    bonds.push({ from, to, order: m.getBondOrder(i), side, wedge });
  }
  return JSON.stringify({ atoms, bonds, smiles: m.toIsomericSmiles(), molfile: m.toMolfile() });
}

function readSmiles(smiles) {
  // A placeholder such as R would silently become carbon.
  if (smiles.includes('*')) return null;
  return describe(Molecule.fromSmiles(smiles));
}

/** Turns a clean drawing the way the atoms were before. Atoms without an old place, at the end, are ignored. */
function turnLike(m, places) {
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
  // Handwriting is never straight: most bonds go to a multiple of 30 degrees.
  let cos = 0, sin = 0;
  for (let i = 0; i < m.getAllBonds(); i++) {
    const from = m.getBondAtom(0, i), to = m.getBondAtom(1, i);
    const angle = 12 * Math.atan2(m.getAtomY(to) - m.getAtomY(from), m.getAtomX(to) - m.getAtomX(from));
    cos += Math.cos(angle);
    sin += Math.sin(angle);
    if (best.mirror > 0) continue;
    // Seen from behind, up is down.
    const type = m.getBondType(i);
    if (type === Molecule.cBondTypeUp) m.setBondType(i, Molecule.cBondTypeDown);
    if (type === Molecule.cBondTypeDown) m.setBondType(i, Molecule.cBondTypeUp);
  }
  turn(1, -Math.atan2(sin, cos) / 12);
}

/** Draws the molecule anew, turned as it was. Only the first atoms, as many as given, had a place. */
function redraw(m, count) {
  const places = [];
  for (let i = 0; i < count; i++) places.push({ x: m.getAtomX(i), y: m.getAtomY(i) });
  m.ensureHelperArrays(Molecule.cHelperParities);
  m.inventCoordinates();
  turnLike(m, places);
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
  redraw(m, atoms.length);
  return describe(m);
}

const bondTypes = [Molecule.cBondTypeSingle, Molecule.cBondTypeDouble, Molecule.cBondTypeTriple];

function addGroup(m, group) {
  const start = m.getAllAtoms();
  m.addMolecule(Molecule.fromSmiles(group));
  // The N of a nitro group counts as a radical while its bond is missing.
  m.setAtomRadical(start, 0);
}

const changes = {
  element: (m, atom, symbol) => m.setAtomicNo(atom, Molecule.getAtomicNoFromLabel(symbol)),
  charge: (m, atom, by) => m.setAtomCharge(atom, m.getAtomCharge(atom) + by),
  // Groups are SMILES that begin with the atom that gets the bond.
  attach: (m, atom, group) => {
    const count = m.getAllAtoms();
    addGroup(m, group);
    m.addBond(atom, count);
    redraw(m, count);
  },
  replace: (m, atom, group) => {
    const count = m.getAllAtoms();
    addGroup(m, group);
    for (let i = 0; i < m.getAllBonds(); i++) {
      for (const end of [0, 1]) if (m.getBondAtom(end, i) === atom) m.setBondAtom(end, i, count);
    }
    m.deleteAtom(atom);
    redraw(m, count - 1);
  },
  connect: (m, atom, other) => m.addBond(atom, other),
  removeAtom: (m, atom) => m.deleteAtom(atom),
  order: (m, bond, order) =>
    m.setBondType(bond, bondTypes[order - 1]),
  removeBond: (m, bond) => m.deleteBond(bond),
};

function change(molfile, name, index, value) {
  const m = Molecule.fromMolfile(molfile);
  changes[name](m, index, value);
  return describe(m);
}
