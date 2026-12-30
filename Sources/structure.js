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

/** The direction with the most room around an atom. */
function freeAngle(m, atom) {
  const angles = [];
  for (let i = 0; i < m.getAllBonds(); i++) {
    const ends = [m.getBondAtom(0, i), m.getBondAtom(1, i)];
    if (!ends.includes(atom)) continue;
    const other = ends[0] === atom ? ends[1] : ends[0];
    angles.push(Math.atan2(m.getAtomY(other) - m.getAtomY(atom), m.getAtomX(other) - m.getAtomX(atom)));
  }
  if (!angles.length) return 0;
  if (angles.length === 1) return angles[0] + 2 * Math.PI / 3;
  angles.sort((a, b) => a - b);
  let best = { gap: 0, angle: 0 };
  angles.forEach((angle, i) => {
    const gap = (i + 1 < angles.length ? angles[i + 1] : angles[0] + 2 * Math.PI) - angle;
    if (gap > best.gap) best = { gap, angle: angle + gap / 2 };
  });
  return best.angle;
}

const changes = {
  element: (m, atom, symbol) => m.setAtomicNo(atom, Molecule.getAtomicNoFromLabel(symbol)),
  charge: (m, atom, by) => m.setAtomCharge(atom, m.getAtomCharge(atom) + by),
  attach: (m, atom) => {
    const angle = freeAngle(m, atom), length = m.getAllBonds() ? m.getAverageBondLength() : 1;
    const added = m.addAtom(6);
    m.setAtomX(added, m.getAtomX(atom) + length * Math.cos(angle));
    m.setAtomY(added, m.getAtomY(atom) + length * Math.sin(angle));
    m.addBond(atom, added);
  },
  connect: (m, atom, other) => m.addBond(atom, other),
  removeAtom: (m, atom) => m.deleteAtom(atom),
  order: (m, bond, order) =>
    m.setBondType(bond, [Molecule.cBondTypeSingle, Molecule.cBondTypeDouble, Molecule.cBondTypeTriple][order - 1]),
  removeBond: (m, bond) => m.deleteBond(bond),
};

function change(molfile, name, index, value) {
  const m = Molecule.fromMolfile(molfile);
  changes[name](m, index, value);
  return describe(m);
}
